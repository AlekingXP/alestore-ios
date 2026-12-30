import 'package:flutter/material.dart';

void main() => runApp(const PruebaG());

class PruebaG extends StatelessWidget {
  const PruebaG({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Prueba G',
      home: Scaffold(
        appBar: AppBar(title: const Text('Prueba G')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'App Flutter mínima. No pide ninguna capacidad adicional.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
