import 'dart:io';

/// The large catalogue lives apart from settings, favourites and watch history.
/// It belongs in application support, not the disposable artwork cache.
class CatalogueStore {
  CatalogueStore(Directory directory)
    : file = File('${directory.path}/catalogue.v1.json');

  final File file;

  Future<String?> read() async {
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// The old file stays readable until a complete replacement is ready. A
  /// failed or interrupted write leaves only a disposable .next file beside it.
  /// Library serializes calls, so writers cannot share that temporary file.
  Future<void> write(String payload) async {
    await file.parent.create(recursive: true);
    final next = File('${file.path}.next');
    await next.writeAsString(payload, flush: true);
    await next.rename(file.path);
  }
}
