import 'package:flutter/material.dart';

import '../../core/device.dart';

/// A title's page: the poster beside the details (TV, computer, tablet), or
/// above them with everything scrolling (a phone held upright).
class DetailLayout extends StatelessWidget {
  /// The poster image, sized here.
  final Widget poster;
  final Widget details;
  const DetailLayout({super.key, required this.poster, required this.details});

  @override
  Widget build(BuildContext context) {
    final art = ClipRRect(borderRadius: BorderRadius.circular(10), child: poster);
    if (Device.compact(context)) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: SizedBox(width: 150, height: 225, child: art)),
            const SizedBox(height: 16),
            details,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 240, height: 360, child: art),
          const SizedBox(width: 32),
          Expanded(child: SingleChildScrollView(child: details)),
        ],
      ),
    );
  }
}
