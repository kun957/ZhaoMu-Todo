// Entry point for the drift web worker.
//
// Compile with:
//   dart compile js -O2 tool/drift_worker.dart -o web/drift_worker.js
//
// The resulting drift_worker.js and the matching sqlite3.wasm (from the
// sqlite3 package release that matches pubspec.lock) must sit in web/ so that
// DriftWebOptions can find them at runtime.
import 'package:drift/wasm.dart';

void main() => WasmDatabase.workerMainForOpen();
