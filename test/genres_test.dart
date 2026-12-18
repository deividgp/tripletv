import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/genre_index.dart';

void main() {
  test('genres in one Spanish spelling', () {
    expect(parseGenres('Misterio / Drama / Sci-Fi & Fantasy'), ['Misterio', 'Drama', 'Ciencia ficción', 'Fantasía']);
    expect(parseGenres('Action & Adventure, Comedy'), ['Acción', 'Aventura', 'Comedia']);
    expect(parseGenres('Terror, Comedia, Misterio'), ['Terror', 'Comedia', 'Misterio']);
    expect(parseGenres('War & Politics'), ['Bélica', 'Política']);
    expect(parseGenres('Acción y Aventura'), ['Acción', 'Aventura']);
    expect(parseGenres('Thriller, thriller'), ['Suspense']);
    expect(parseGenres('Anime'), ['Animación']);
    expect(parseGenres(null), isEmpty);
    expect(parseGenres('  '), isEmpty);
  });
}
