import 'package:flutter/material.dart';

import 'w10/offload_lab_screen.dart';

void main() => runApp(const Week10App());

class Week10App extends StatelessWidget {
  const Week10App({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Week 10',
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
        home: const Week10Home(),
      );
}

class Week10Home extends StatelessWidget {
  const Week10Home({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('MCS4302 Week 10')),
        body: Center(
          child: FilledButton(
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const OffloadLabScreen())),
            child: const Text('Open offload lab'),
          ),
        ),
      );
}
