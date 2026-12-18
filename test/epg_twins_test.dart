import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/epg_service.dart';
import 'package:tripletv/xtream/models.dart';

LiveChannel ch(int id, String name, [String? epg]) => LiveChannel(id: id, name: name, epgChannelId: epg);

void main() {
  test('channel names match across categories', () {
    expect(channelNameKey('ES: LA 1 ᴴᴰ'), 'la 1');
    expect(channelNameKey('M+: LA 1 ᴿᴬᵂ'), 'la 1');
    expect(channelNameKey('ES| ANTENA 3 FHD'), 'antena 3');
    expect(channelNameKey('M+: DAZN F1 ᴿᴬᵂ'), 'dazn f1');
    expect(channelNameKey('ES: MOVISTAR PLUS+ ᴴᴰ'), 'movistar plus+');
    expect(channelNameKey('ES: AZ CORAZÓN ᴴᴰ'), 'az corazon');
    expect(channelNameKey('M+: M.LALIGA 2 ᴿᴬᵂ'), 'm laliga 2');
    expect(channelNameKey('USI AT&T 60fps'), isNot(contains('60fps')));
  });

  test('a channel without guide borrows a twin, preferring the same prefix', () {
    final m = guideSources([
      ch(1, 'M+: LA 1 ᴿᴬᵂ', 'La1.es'),
      ch(2, 'ES: LA 1 ᴴᴰ'),
      ch(3, 'ES: LA 2 ᴴᴰ'),
      ch(4, 'ES: ANTENA 3 HD', 'A3.es'),
      ch(5, 'MX: ANTENA 3', 'A3.mx'),
      ch(6, 'ES: ANTENA 3 ᴴᴰ'),
      ch(7, 'ES: CUATRO', ''),
      ch(8, 'US: ANIMAL PLANET HD', 'AnimalPlanet.us'),
      ch(9, 'ES: ANIMAL PLANET ᴴᴰ'),
      ch(10, 'TV: TELECINCO ᴿᴬᵂ', 'Telecinco.es'),
      ch(11, 'TF: TELECINCO ᴿᴬᵂ'),
      ch(12, 'UK: CNN', 'CNN.uk'),
      ch(13, 'US: CNN', 'CNN.us'),
      ch(14, 'ETH: CNN'),
      ch(15, 'ES: AMC HD', 'AMC.es'),
      ch(16, 'US: AMC', 'AMC.us'),
      ch(17, 'MX: AMC'),
    ]);
    expect(m[1], 1);
    expect(m[2], 1);
    expect(m[3], isNull);
    expect(m[6], 4); // same "ES" prefix over the Mexican one
    expect(m[7], isNull); // an empty guide id is no guide id
    expect(m[9], isNull); // the US schedule is not the Spanish one
    expect(m[11], 10); // no country in the prefix, every twin is Spanish
    expect(m[14], isNull); // no country, twins from two countries
    expect(m[17], isNull); // Mexico: neither the Spanish nor the US guide
  });
}
