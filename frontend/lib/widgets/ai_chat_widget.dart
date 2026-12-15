import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../services/api_service.dart';

/// Gemini money buddy. The backend holds the API key and adds the user's own expense data
/// to the prompt, so the app only sends the conversation.
class AIChatWidget extends StatefulWidget {
  const AIChatWidget({Key? key}) : super(key: key);

  @override
  State<AIChatWidget> createState() => _AIChatWidgetState();
}

class _AIChatWidgetState extends State<AIChatWidget> {
  final _api = ApiService();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<Map<String, String>> _messages = []; // {'role': 'user'|'model', 'text': ...}
  bool _isTyping = false;

  static const _starters = [
    'Where did my money go this month? 💸',
    'Roast my spending 🔥',
    'How can I save ₹5,000 next month?',
    "What's my biggest category?",
  ];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    text = text.trim();
    if (text.isEmpty || _isTyping) return;
    HapticFeedback.lightImpact();
    _input.clear();
    setState(() {
      _messages.add({'role': 'user', 'text': text});
      _isTyping = true;
    });
    _toBottom();
    try {
      // The server takes at most 50 turns; send the recent ones, starting on a user turn.
      var recent = _messages.sublist(_messages.length > 40 ? _messages.length - 40 : 0);
      if (recent.first['role'] != 'user') recent = recent.sublist(1);
      final reply = await _api.aiChat(recent);
      if (mounted) setState(() => _messages.add({'role': 'model', 'text': reply}));
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (mounted) {
        setState(() => _messages.add({
              'role': 'model',
              'text': msg.contains('GEMINI_API_KEY')
                  ? "🔑 I'm not switched on yet: the server needs a **Gemini API key**.\n\n"
                      'Set `GEMINI_API_KEY` where the backend runs, restart it, and ask me again.'
                  : '😵 Couldn\'t reach Gemini right now ($msg). Try again in a sec.',
            }));
      }
    } finally {
      if (mounted) setState(() => _isTyping = false);
      _toBottom();
    }
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent + 120,
              duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
        }
      });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(children: [
      Expanded(
        child: _messages.isEmpty
            ? _welcome(cs)
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                itemCount: _messages.length + (_isTyping ? 1 : 0),
                itemBuilder: (context, i) =>
                    i == _messages.length ? _typing(cs) : _bubble(_messages[i], cs),
              ),
      ),
      _composer(cs),
    ]);
  }

  Widget _welcome(ColorScheme cs) => ListView(padding: const EdgeInsets.all(20), children: [
        const SizedBox(height: 12),
        const Center(child: Text('✨', style: TextStyle(fontSize: 48))),
        const SizedBox(height: 10),
        Center(
          child: Text('Your money buddy',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text('Powered by Gemini. Ask anything about your spending.',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [for (final s in _starters) ActionChip(label: Text(s), onPressed: () => _send(s))],
        ),
      ]);

  Widget _bubble(Map<String, String> m, ColorScheme cs) {
    final me = m['role'] == 'user';
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .8),
        decoration: BoxDecoration(
          color: me ? cs.primary : cs.surface,
          border: me ? null : Border.all(color: cs.outlineVariant),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(me ? 20 : 6),
            bottomRight: Radius.circular(me ? 6 : 20),
          ),
        ),
        child: me
            ? Text(m['text']!, style: TextStyle(color: cs.onPrimary, fontSize: 15))
            : MarkdownBody(
                data: m['text']!,
                selectable: true,
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                  p: TextStyle(color: cs.onSurface, fontSize: 15, height: 1.4),
                ),
              ),
      ),
    );
  }

  Widget _typing(ColorScheme cs) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border.all(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const _Dots(),
        ),
      );

  Widget _composer(ColorScheme cs) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: _send,
                decoration: InputDecoration(
                  hintText: 'Ask about your money…',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                  fillColor: cs.surfaceContainerHighest,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _isTyping ? null : () => _send(_input.text),
              icon: const Icon(Icons.arrow_upward_rounded),
              tooltip: 'Send',
            ),
          ]),
        ),
      );
}

class _Dots extends StatefulWidget {
  const _Dots();

  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Opacity(
              opacity: .3 + .7 * (1 - ((_c.value * 3 - i) % 3 - 1).abs().clamp(0, 1)),
              child: CircleAvatar(radius: 4, backgroundColor: color),
            ),
          ),
      ]),
    );
  }
}

/// Full-screen chat, opened from Home's "Ask AI".
class AiChatPage extends StatelessWidget {
  const AiChatPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Ask AI ✨')),
        body: const AIChatWidget(),
      );
}
