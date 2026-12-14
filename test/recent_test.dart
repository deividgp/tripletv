import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/ui/screens/home_feed_screen.dart';

void main() {
  test('newest N without sorting everything matches a full sort', () {
    final rnd = Random(1);
    final items = [for (var i = 0; i < 50000; i++) DateTime(2020).add(Duration(minutes: rnd.nextInt(3000000)))];
    items.add(DateTime(2030)); // the newest
    final sw = Stopwatch()..start();
    final top = recentForTest(items, 300);
    sw.stop();
    final full = [...items]..sort((a, b) => b.compareTo(a));
    expect(top, full.take(300).toList());
    expect(top.first, DateTime(2030));
    // ignore: avoid_print
    print('top-300 of 50k in ${sw.elapsedMilliseconds} ms');
  });
}
