import 'package:expense_tracker/utils/prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('every tile starts on Cards; moves, shifts and Off are saved', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    expect(Board.on('cards'), Board.names.keys.toList());
    expect(Board.on('home'), isEmpty);

    await Board.move('fuel', 'off');
    await Board.move('next', 'home');
    await Board.move('hero', 'home');
    expect(Board.on('home'), ['hero', 'next']); // keeps the order
    expect(Board.on('cards').contains('fuel'), isFalse);

    await Board.shift('next', -1);
    expect(Board.on('home'), ['next', 'hero']);
    await Board.shift('next', -1); // already first: no change
    expect(Board.on('home'), ['next', 'hero']);
    await Board.shift('cards', 1); // swaps with the next tile on Cards, skipping ones on other pages
    expect(Board.on('cards').take(2), ['trend', 'cards']);

    await Prefs.load(); // as on the next app start
    expect([Board.on('home'), Board.pageOf('fuel')], [
      ['next', 'hero'],
      'off'
    ]);
  });

  test('a saved layout from an older version gets the new tiles on Cards; junk is dropped', () async {
    SharedPreferences.setMockInitialValues({
      'board': ['next:home', 'nope:home', 'fuel:moon', 'hero:cards']
    });
    await Prefs.load();
    expect(Board.layout.value.first, ('next', 'home'));
    expect(Board.layout.value.length, Board.names.length);
    expect(Board.pageOf('fuel'), 'cards');
  });
}
