import 'package:flutter/widgets.dart';

import 'app.dart';
import 'store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final store = MemoweStore();
  runApp(MemoweApp(store: store));
  store.initialize();
}
