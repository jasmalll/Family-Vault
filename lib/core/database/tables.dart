import 'package:drift/drift.dart';

class Sections extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get type => text()(); // member | custom | bills
  TextColumn get icon => text().withDefault(const Constant('folder'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

class Documents extends Table {
  TextColumn get id => text()();
  TextColumn get sectionId =>
      text().references(Sections, #id, onDelete: KeyAction.cascade)();
  TextColumn get category => text()(); // id_proofs | medical | property | education | photos_pdfs | other
  TextColumn get title => text()();
  TextColumn get tags => text().withDefault(const Constant(''))();
  TextColumn get mime => text()();
  IntColumn get sizeBytes => integer()();
  TextColumn get encPath => text()();
  TextColumn get wrappedKey => text()(); // per-file key, wrapped by master key
  TextColumn get nonce => text()();
  TextColumn get thumbEncPath => text().nullable()();
  DateTimeColumn get expiryDate => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// One household bill. Amounts are stored in paise (integer) to avoid
/// floating-point rounding. An optional receipt is a regular encrypted
/// document (section "bills") referenced by [receiptDocumentId].
@DataClassName('Bill')
class BillMeta extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  IntColumn get amountPaise => integer()();
  DateTimeColumn get dueDate => dateTime()();
  BoolColumn get isPaid => boolean().withDefault(const Constant(false))();
  DateTimeColumn get paidAt => dateTime().nullable()();
  TextColumn get recurrence => text().withDefault(const Constant('none'))();
  TextColumn get tags => text().withDefault(const Constant(''))();
  TextColumn get receiptDocumentId => text()
      .nullable()
      .references(Documents, #id, onDelete: KeyAction.setNull)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
