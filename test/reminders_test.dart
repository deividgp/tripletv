import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/state/reminders.dart';
import 'package:tripletv/xtream/epg.dart';
import 'package:tripletv/xtream/models.dart';

void main() {
  test('reminders: toggled per programme, kept, listed per list', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final r = Reminders(prefs)..setProfile('a');
    const ch = LiveChannel(id: 7, name: 'ES: LA 1');
    final soon = DateTime.now().add(const Duration(hours: 2));
    final p = EpgProgram(title: 'Telediario', start: soon, end: soon.add(const Duration(minutes: 40)));
    r.toggle(ch, p);
    expect(r.has(ch, p), isTrue);
    expect(r.upcoming.single.title, 'Telediario');

    // Kept on the device, and only for its list.
    final again = Reminders(prefs)..setProfile('a');
    expect(again.upcoming.single.channel.name, 'ES: LA 1');
    again.setProfile('b');
    expect(again.upcoming, isEmpty);

    r.toggle(ch, p);
    expect(r.has(ch, p), isFalse);
    r.dispose();
    again.dispose();
  });
}
