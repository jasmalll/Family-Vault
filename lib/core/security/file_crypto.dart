import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class EncryptResult {
  const EncryptResult(this.plainLength, this.noncePrefix);
  final int plainLength;
  final Uint8List noncePrefix;
}

/// Chunked AES-256-GCM file format ("FVLT", version 1):
///
///   header (17 bytes): magic "FVLT" | version | chunkSize (u32 BE) | 8-byte random nonce prefix
///   then, per chunk:   ciphertext | 16-byte GCM tag
///
/// - chunk nonce = noncePrefix || chunkIndex (u32 BE), so nonces never repeat
/// - the 8-byte prefix comes from Random.secure() once per file; it is bound
///   to a per-file (or per-backup, KDF-derived) key, so a (key, nonce) pair is
///   never reused. The on-disk format is unchanged from earlier releases.
/// - AAD = header || chunkIndex || isLastChunk, which binds every chunk to its
///   position and to the end of the file: reordering, dropping or truncating
///   chunks makes authentication fail.
class FileCrypto {
  static const defaultChunkSize = 1024 * 1024; // 1 MiB
  static const _magic = [0x46, 0x56, 0x4C, 0x54]; // "FVLT"
  static const _version = 1;
  static const _headerLength = 17;
  static const _macLength = 16;
  static const _maxChunkSize = 16 * 1024 * 1024;
  static const _maxChunks = 0xFFFFFFFF; // chunk counter is a u32

  /// AES-256 key length in bytes.
  static const keyLength = 32;

  /// Cryptographically secure random bytes (OS CSPRNG via Random.secure()).
  /// This is the only random source used for nonces, salts and keys.
  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  /// Best-effort overwrite of a key/secret buffer. Silently ignores buffers
  /// that cannot be modified (e.g. unmodifiable views).
  static void zeroize(List<int> bytes) {
    try {
      bytes.fillRange(0, bytes.length, 0);
    } catch (_) {}
  }

  /// Throws unless [key] is exactly 256 bits. The message never contains key
  /// material.
  static Future<void> requireAes256Key(SecretKey key) async {
    // Not zeroized here: depending on the SecretKey implementation the list
    // may be the key's own storage rather than a copy.
    final ok = (await key.extractBytes()).length == keyLength;
    if (!ok) {
      throw ArgumentError('An AES-256 key must be exactly 32 bytes.');
    }
  }

  static Uint8List _header(int chunkSize, Uint8List prefix) {
    final b = Uint8List(_headerLength);
    b.setRange(0, 4, _magic);
    b[4] = _version;
    ByteData.sublistView(b).setUint32(5, chunkSize, Endian.big);
    b.setRange(9, 17, prefix);
    return b;
  }

  static Uint8List _nonce(Uint8List prefix, int counter) {
    final n = Uint8List(12);
    n.setRange(0, 8, prefix);
    ByteData.sublistView(n).setUint32(8, counter, Endian.big);
    return n;
  }

  static Uint8List _aad(Uint8List header, int counter, bool last) {
    final a = Uint8List(_headerLength + 5);
    a.setRange(0, _headerLength, header);
    ByteData.sublistView(a).setUint32(_headerLength, counter, Endian.big);
    a[_headerLength + 4] = last ? 1 : 0;
    return a;
  }

  /// Streams [source] through AES-256-GCM into [dest]. Never holds more than
  /// about two chunks in memory. Deletes [dest] if anything fails.
  static Future<EncryptResult> encryptStream({
    required Stream<List<int>> source,
    required File dest,
    required SecretKey key,
    int chunkSize = defaultChunkSize,
    List<int>? leading,
  }) async {
    if (chunkSize <= 0 || chunkSize > _maxChunkSize) {
      throw ArgumentError('Invalid chunk size.');
    }
    await requireAes256Key(key);
    final aes = AesGcm.with256bits();
    final prefix = randomBytes(8); // fresh random per file; see class docs
    final header = _header(chunkSize, prefix);
    final sink = dest.openWrite();
    final buffer = BytesBuilder(copy: false);
    var counter = 0;
    var total = 0;

    Future<void> emit(Uint8List plain, bool last) async {
      if (counter >= _maxChunks) {
        throw const FormatException('File is too large to encrypt.');
      }
      final box = await aes.encrypt(
        plain,
        secretKey: key,
        nonce: _nonce(prefix, counter),
        aad: _aad(header, counter, last),
      );
      sink.add(box.cipherText);
      sink.add(box.mac.bytes);
      counter++;
      total += plain.length;
    }

    try {
      if (leading != null) sink.add(leading); // caller's own file header
      sink.add(header);
      await for (final data in source) {
        buffer.add(data);
        // Strictly greater: always keep >= 1 byte back, so the final chunk
        // is known to be the last one when the stream ends.
        while (buffer.length > chunkSize) {
          final all = buffer.takeBytes();
          await emit(Uint8List.sublistView(all, 0, chunkSize), false);
          buffer.add(Uint8List.sublistView(all, chunkSize));
        }
      }
      final rest = buffer.takeBytes();
      if (rest.isEmpty) {
        throw const FormatException('Cannot encrypt an empty file.');
      }
      await emit(rest, true);
      await sink.flush();
      await sink.close();
      return EncryptResult(total, prefix);
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<EncryptResult> encryptBytes({
    required Uint8List data,
    required File dest,
    required SecretKey key,
    int chunkSize = defaultChunkSize,
  }) =>
      encryptStream(
        source: Stream.value(data),
        dest: dest,
        key: key,
        chunkSize: chunkSize,
      );

  /// Decrypts a whole file into memory (nothing is written to disk).
  /// Throws if the file was modified, truncated or the key is wrong.
  static Future<Uint8List> decryptToBytes({
    required File src,
    required SecretKey key,
  }) async {
    final out = BytesBuilder(copy: false);
    await for (final chunk in decryptChunks(src: src, key: key)) {
      out.add(chunk);
    }
    return out.takeBytes();
  }

  /// Streams the plaintext chunk by chunk (each chunk is authenticated before
  /// it is yielded). [offset] skips a caller-defined header in front of the
  /// encrypted stream. Truncation is detected when the last chunk is reached,
  /// so callers must consume the whole stream before trusting the result.
  static Stream<Uint8List> decryptChunks({
    required File src,
    required SecretKey key,
    int offset = 0,
  }) async* {
    await requireAes256Key(key);
    final aes = AesGcm.with256bits();
    final raf = await src.open();
    try {
      final length = await raf.length();
      if (length - offset < _headerLength + _macLength + 1) {
        throw const FormatException('Encrypted file is too short.');
      }
      await raf.setPosition(offset);
      final header = await raf.read(_headerLength);
      var magicOk = header.length == _headerLength;
      for (var i = 0; magicOk && i < 4; i++) {
        if (header[i] != _magic[i]) magicOk = false;
      }
      if (!magicOk || header[4] != _version) {
        throw const FormatException('Not a vault file.');
      }
      final chunkSize = ByteData.sublistView(header).getUint32(5, Endian.big);
      if (chunkSize == 0 || chunkSize > _maxChunkSize) {
        throw const FormatException('Invalid chunk size.');
      }
      final prefix = Uint8List.fromList(header.sublist(9, 17));
      final fullBlock = chunkSize + _macLength;

      var pos = offset + _headerLength;
      var counter = 0;
      while (pos < length) {
        final remaining = length - pos;
        final last = remaining <= fullBlock;
        final blockLen = last ? remaining : fullBlock;
        if (blockLen <= _macLength) {
          throw const FormatException('Corrupt encrypted file.');
        }
        final block = await raf.read(blockLen);
        if (block.length != blockLen) {
          throw const FormatException('Unexpected end of file.');
        }
        final box = SecretBox(
          Uint8List.sublistView(block, 0, blockLen - _macLength),
          nonce: _nonce(prefix, counter),
          mac: Mac(Uint8List.sublistView(block, blockLen - _macLength)),
        );
        final plain = await aes.decrypt(
          box,
          secretKey: key,
          aad: _aad(header, counter, last),
        );
        yield plain is Uint8List ? plain : Uint8List.fromList(plain);
        pos += blockLen;
        counter++;
      }
    } finally {
      await raf.close();
    }
  }
}

/// Wraps / unwraps a per-file data key with the master key from Keystore.
/// The document id is bound in as AAD, so a wrapped key cannot be moved to
/// another row.
///
/// Stored format (unchanged): base64( nonce(12) | key(32) | tag(16) ).
class KeyWrap {
  static const _nonceLength = 12;
  static const _macLength = 16;
  static const _wrappedLength =
      _nonceLength + FileCrypto.keyLength + _macLength;

  static List<int> _aad(String docId) => utf8.encode('fvlt-key:$docId');

  static Future<String> wrap(
    SecretKey master,
    List<int> fileKey,
    String docId,
  ) async {
    await FileCrypto.requireAes256Key(master);
    if (fileKey.length != FileCrypto.keyLength) {
      throw ArgumentError('A file key must be exactly 32 bytes.');
    }
    final box = await AesGcm.with256bits().encrypt(
      fileKey,
      secretKey: master,
      nonce: FileCrypto.randomBytes(_nonceLength), // fresh Random.secure() nonce
      aad: _aad(docId),
    );
    return base64Encode(box.concatenation());
  }

  static Future<SecretKey> unwrap(
    SecretKey master,
    String wrapped,
    String docId,
  ) async {
    await FileCrypto.requireAes256Key(master);
    final raw = base64Decode(wrapped);
    if (raw.length != _wrappedLength) {
      throw const FormatException('Invalid wrapped key.');
    }
    final box = SecretBox.fromConcatenation(
      raw,
      nonceLength: _nonceLength,
      macLength: _macLength,
    );
    final bytes = await AesGcm.with256bits()
        .decrypt(box, secretKey: master, aad: _aad(docId));
    if (bytes.length != FileCrypto.keyLength) {
      FileCrypto.zeroize(bytes);
      throw const FormatException('Invalid wrapped key.');
    }
    return SecretKey(bytes);
  }
}
