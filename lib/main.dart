import 'package:flutter/material.dart';

void main() => runApp(const TeslaMidiApp());

class TeslaMidiApp extends StatelessWidget {
  const TeslaMidiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Tesla MIDI',
      home: Scaffold(body: Center(child: Text('Tesla MIDI'))),
    );
  }
}
