import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/storage/temp_cleaner.dart';
import '../domain/doc_utils.dart';

enum ImportSource { camera, gallery, pdf }

class ImportException implements Exception {
  const ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A file chosen by the user. Reading is lazy; [cleanup] removes any
/// plaintext copy the picker left in the cache directory.
class PickedSource {
  PickedSource({
    required this.name,
    required this.mime,
    required this.length,
    required this.openRead,
    required this.readAll,
    required this.cleanup,
  });

  final String name;
  final String mime;
  final int length;
  final Stream<List<int>> Function() openRead;
  final Future<Uint8List> Function() readAll;
  final Future<void> Function() cleanup;
}

class DocumentPicker {
  /// Documents are decrypted fully in memory for viewing, so cap the size.
  static const maxBytes = 40 * 1024 * 1024;

  final _images = ImagePicker();

  Future<PickedSource?> pick(ImportSource source) async {
    switch (source) {
      case ImportSource.camera:
        return _fromXFile(await _images.pickImage(
          source: ImageSource.camera,
          maxWidth: 2800,
          maxHeight: 2800,
          imageQuality: 90,
        ));
      case ImportSource.gallery:
        return _fromXFile(await _images.pickImage(
          source: ImageSource.gallery,
          maxWidth: 2800,
          maxHeight: 2800,
          imageQuality: 90,
        ));
      case ImportSource.pdf:
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
        );
        return file == null ? null : _fromPlatformFile(file);
    }
  }

  Future<PickedSource?> _fromXFile(XFile? x) async {
    if (x == null) return null;
    final path = x.path;
    final name = x.name.isNotEmpty ? x.name : path.split('/').last;
    final mime = mimeFromName(name) ?? mimeFromName(path) ?? x.mimeType;
    final length = await x.length();
    if (mime == null || !mime.startsWith('image/')) {
      await TempCleaner.deleteIfTemp(path);
      throw const ImportException('That file type is not supported.');
    }
    if (length > maxBytes) {
      await TempCleaner.deleteIfTemp(path);
      throw const ImportException('That file is larger than 40 MB.');
    }
    return PickedSource(
      name: name,
      mime: mime,
      length: length,
      openRead: () => File(path).openRead(),
      readAll: () => File(path).readAsBytes(),
      cleanup: () => TempCleaner.deleteIfTemp(path),
    );
  }

  /// file_picker 13 reports the length as nullable; fall back to the file on
  /// disk, then to counting the bytes of the stream.
  Future<int> _lengthOf(PlatformFile f, String? path) async {
    final reported = await f.length();
    if (reported != null) return reported;
    if (path != null) return File(path).length();
    var n = 0;
    await for (final c in f.readAsByteStream()) {
      n += c.length;
    }
    return n;
  }

  Future<PickedSource?> _fromPlatformFile(PlatformFile f) async {
    final path = f.path;
    final length = await _lengthOf(f, path);
    final mime = mimeFromName(f.name);
    if (mime == null) {
      await TempCleaner.deleteIfTemp(path);
      throw const ImportException('That file type is not supported.');
    }
    if (length == null) {
      await TempCleaner.deleteIfTemp(path);
      throw const ImportException('Could not determine the file size.');
    }
    if (length > maxBytes) {
      await TempCleaner.deleteIfTemp(path);
      throw const ImportException('That file is larger than 40 MB.');
    }
    return PickedSource(
      name: f.name,
      mime: mime,
      length: length,
      openRead: () => path != null ? File(path).openRead() : f.readAsByteStream(),
      readAll: () async {
        if (path != null) return File(path).readAsBytes();
        final b = BytesBuilder(copy: false);
        await for (final c in f.readAsByteStream()) {
          b.add(c);
        }
        return b.takeBytes();
      },
      cleanup: () => TempCleaner.deleteIfTemp(path),
    );
  }
}

final documentPickerProvider = Provider<DocumentPicker>((_) => DocumentPicker());
