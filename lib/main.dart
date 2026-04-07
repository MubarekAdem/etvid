import 'package:flutter/material.dart';

import 'src/features/subtitle_editor/subtitle_editor_page.dart';

void main() {
  runApp(const EtVidApp());
}

class EtVidApp extends StatelessWidget {
  const EtVidApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EtVid Subtitle Studio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2DAEF3),
          brightness: Brightness.dark,
        ),
      ),
      home: const SubtitleEditorPage(),
    );
  }
}
