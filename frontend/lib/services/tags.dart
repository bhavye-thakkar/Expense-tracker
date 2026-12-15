import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';

/// A tag the user made, e.g. "Chai" with words ["chai", "tea", "pan parlour"]. An expense whose note or
/// category has one of the words is in the tag on its own (old ones too, and every new one), on top of
/// expenses tagged by hand. Change the words and the tag's expenses change with them.
class TagRule {
  final String name;
  final List<String> words;

  const TagRule(this.name, [this.words = const []]);

  bool matches(Expense e) {
    final text = '${e.description} ${e.category}';
    return words.any((w) => RegExp('(^|[^\\w])${RegExp.escape(w)}(\$|[^\\w])', caseSensitive: false).hasMatch(text));
  }

  Map<String, dynamic> toJson() => {'name': name, 'words': words};

  factory TagRule.fromJson(Map<String, dynamic> j) => TagRule(j['name'], List<String>.from(j['words'] ?? const []));
}

/// The user's tags.
// ponytail: kept on this phone (SharedPreferences) like regular payments; hand-picked tags are saved on each
// expense on the server. Move the rules to the backend if the app is used on two devices.
class Tags {
  static const _key = 'tags';
  static final list = ValueNotifier<List<TagRule>>([]);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    list.value = [for (final s in p.getStringList(_key) ?? <String>[]) TagRule.fromJson(jsonDecode(s))];
  }

  static Future<void> _save(List<TagRule> v) async {
    list.value = v;
    await (await SharedPreferences.getInstance()).setStringList(_key, [for (final t in v) jsonEncode(t.toJson())]);
  }

  /// Adds [t], or replaces the tag with the same name (any case) in place.
  static Future<void> put(TagRule t) {
    final i = list.value.indexWhere((x) => x.name.toLowerCase() == t.name.toLowerCase());
    return _save(i < 0 ? [...list.value, t] : ([...list.value]..[i] = t));
  }

  static Future<void> remove(String name) =>
      _save([for (final t in list.value) if (t.name.toLowerCase() != name.toLowerCase()) t]);
}

/// Whether [e] is in [tag]: tagged by hand, or one of the tag's words is in it.
bool hasTag(Expense e, TagRule tag) => e.tags.any((t) => t.toLowerCase() == tag.name.toLowerCase()) || tag.matches(e);

/// Every tag of [e]: the hand-picked ones, then each of [rules] (default: the user's) whose words match. No repeats.
List<String> tagsOf(Expense e, [List<TagRule>? rules]) {
  final out = <String, String>{for (final t in e.tags) t.toLowerCase(): t};
  for (final r in rules ?? Tags.list.value) {
    if (r.matches(e)) out.putIfAbsent(r.name.toLowerCase(), () => r.name);
  }
  return out.values.toList();
}

/// "New tag" (or edit [tag]'s words): a name, and words that add it on their own. Saves and returns it, or null.
Future<TagRule?> editTag(BuildContext context, {TagRule? tag}) async {
  FocusManager.instance.primaryFocus?.unfocus(); // or the keyboard pops back up for the field under the dialog
  final name = TextEditingController(text: tag?.name), words = TextEditingController(text: tag?.words.join(', '));
  final saved = await showDialog<TagRule>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tag == null ? 'New tag' : 'Edit #${tag.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        if (tag == null)
          TextField(
            controller: name,
            autofocus: true,
            maxLength: 30,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Tag name', hintText: 'Goa trip, Chai, Office…'),
          ),
        TextField(
          controller: words,
          autofocus: tag != null,
          decoration: const InputDecoration(
            labelText: 'Auto-tag words',
            hintText: 'chai, tea, pan parlour',
            helperText: 'Expenses whose note has one of these get the tag on their own. '
                'Comma separated; leave empty to tag by hand only.',
            helperMaxLines: 3,
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () {
            final n = name.text.trim().replaceAll('#', '');
            if (n.isEmpty) return;
            Navigator.pop(ctx, TagRule(n, [for (final w in words.text.split(',')) if (w.trim().isNotEmpty) w.trim()]));
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (saved != null) await Tags.put(saved);
  return saved;
}
