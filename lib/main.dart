import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'pages/home_shell.dart';
import 'providers/app_state.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final appState = AppState();
  appState.init();
  runApp(
    ChangeNotifierProvider.value(
      value: appState,
      child: const SongGuoApp(),
    ),
  );
}

class SongGuoApp extends StatelessWidget {
  const SongGuoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '松果绘图',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomeShell(),
    );
  }
}
