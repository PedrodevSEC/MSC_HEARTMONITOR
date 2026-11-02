import 'package:flutter/material.dart';

class BpmCard extends StatelessWidget {
  final int bpm;
  final bool compact;

  const BpmCard({super.key, required this.bpm, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final content =
        compact
            ? Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.favorite, color: Colors.red, size: 34),
                const SizedBox(width: 12),
                Text(
                  "$bpm",
                  style: const TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  "BPM",
                  style: TextStyle(fontSize: 18, color: Colors.white70),
                ),
              ],
            )
            : Column(
              children: [
                const Icon(Icons.favorite, color: Colors.red, size: 52),
                const SizedBox(height: 16),
                Text(
                  "$bpm",
                  style: const TextStyle(
                    fontSize: 60,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const Text(
                  "BPM",
                  style: TextStyle(fontSize: 18, color: Colors.white70),
                ),
              ],
            );

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      color: Colors.white.withOpacity(0.1),
      elevation: 8,
      margin: EdgeInsets.symmetric(horizontal: compact ? 30 : 40),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 20),
        child: content,
      ),
    );
  }
}
