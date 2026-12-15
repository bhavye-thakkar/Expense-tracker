import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/tags.dart';
import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:shared_preferences/shared_preferences.dart';

Expense _e(String note, {String category = 'Food', List<String> tags = const []}) =>
    Expense(category: category, amount: 20, description: note, paymentMethod: 'UPI', tags: tags);

void main() {
  const chai = TagRule('Chai', ['chai', 'pan parlour']);

  test('words match whole words in the note or category, any case', () {
    expect(chai.matches(_e('Chai · Chai Ki Pyali Pan parlour')), isTrue);
    expect(chai.matches(_e('Firangi PAN PARLOUR')), isTrue); // two-word phrase
    expect(chai.matches(_e('Chaitanya Stores')), isFalse); // not inside other words
    expect(const TagRule('Eating out', ['food']).matches(_e('Mc Donalds')), isTrue); // category Food
    expect(const TagRule('Hand only').matches(_e('chai')), isFalse); // no words: only by hand
    expect(const TagRule('C++', ['c++', '(x']).matches(_e('c++ book')), isTrue); // odd characters don't break it
  });

  test('tagsOf: hand-picked first, then matching tags, no repeats in any case', () {
    final rules = [chai, const TagRule('Goa trip', ['goa'])];
    expect(tagsOf(_e('Chai at Goa beach', tags: ['chai', 'Friends']), rules), ['chai', 'Friends', 'Goa trip']);
    expect(tagsOf(_e('Xerox'), rules), isEmpty);
  });

  test('hasTag: by hand or by words', () {
    expect(hasTag(_e('Xerox', tags: ['CHAI']), chai), isTrue);
    expect(hasTag(_e('chai'), chai), isTrue);
    expect(hasTag(_e('Xerox'), chai), isFalse);
  });

  test('Tags store: add new, replace same name in place, remove, survive a reload', () async {
    SharedPreferences.setMockInitialValues({});
    await Tags.load();
    await Tags.put(const TagRule('QA', ['qa test'])); // a brand-new tag (this crashed once: RangeError)
    await Tags.put(const TagRule('Goa trip'));
    await Tags.put(const TagRule('qa', ['qa', 'test'])); // same name, other case: replaced where it was
    expect([for (final t in Tags.list.value) '${t.name}:${t.words.join('+')}'], ['qa:qa+test', 'Goa trip:']);
    await Tags.remove('QA');
    await Tags.load(); // what was saved, read back
    expect([for (final t in Tags.list.value) t.name], ['Goa trip']);
  });

  test('tags round-trip through JSON (rules on the phone, hand tags on the server)', () {
    final back = TagRule.fromJson(chai.toJson());
    expect([back.name, back.words], [chai.name, chai.words]);
    final e = Expense.fromJson({..._e('x', tags: ['Goa']).toJson(), 'id': 1});
    expect(e.tags, ['Goa']);
    expect(Expense.fromJson({..._e('x').toJson()}..remove('tags')).tags, isEmpty); // old expenses have none
  });
}
