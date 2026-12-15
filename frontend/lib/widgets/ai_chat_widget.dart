import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../services/api_service.dart';
import '../theme.dart';
import 'motion.dart';

/// Gemini chat about the user's money. The backend holds the API key and adds the user's own
/// expense data to the prompt, so the app only sends the conversation.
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
    (Icons.pie_chart_outline_rounded, blockIndigo, 'Where did my money go this month?'),
    (Icons.content_cut_rounded, blockForest, 'Which category should I cut first?'),
    (Icons.savings_outlined, blockLime, 'How can I save more next month?'),
    (Icons.compare_arrows_rounded, blockPeriwinkle, 'Compare this month with last month'),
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
                  ? 'The server has no **Gemini API key** yet.\n\n'
                      'Set `GEMINI_API_KEY` where the backend runs, restart it, and ask again.'
                  : 'Could not reach Gemini ($msg). Try again.',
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
            ? _welcome()
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                itemCount: _messages.length + (_isTyping ? 1 : 0),
                // each message slides in as it arrives (keyed so old ones don't replay)
                itemBuilder: (context, i) => Entrance(
                  key: ValueKey(i == _messages.length ? 'typing' : i),
                  offset: 14,
                  child: i == _messages.length ? _typing(cs) : _bubble(_messages[i], cs),
                ),
              ),
      ),
      _composer(cs),
    ]);
  }

  /// Starter questions as a 2x2 grid of color blocks.
  Widget _welcome() => ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
        for (var r = 0; r < _starters.length; r += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = r; i < r + 2 && i < _starters.length; i++) ...[
                  if (i > r) const SizedBox(width: 12),
                  Expanded(
                    child: Block(
                      color: _starters[i].$2,
                      onTap: () => _send(_starters[i].$3),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        IconRing(_starters[i].$1),
                        const SizedBox(height: 28),
                        Text(_starters[i].$3,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, height: 1.25)),
                      ]),
                    ),
                  ),
                ],
              ]),
            ),
          ),
      ]);

  Widget _bubble(Map<String, String> m, ColorScheme cs) {
    final me = m['role'] == 'user';
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .8),
        decoration: BoxDecoration(
          color: me ? cs.onSurface : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(me ? 20 : 6),
            bottomRight: Radius.circular(me ? 6 : 20),
          ),
        ),
        child: me
            ? Text(m['text']!, style: TextStyle(color: cs.surface, fontSize: 15))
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(20)),
          child: const _Dots(),
        ),
      );

  Widget _composer(ColorScheme cs) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: _send,
                decoration: InputDecoration(
                  hintText: 'Ask about your money',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                  enabledBorder:
                      OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: cs.onSurface, width: 1.5)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                ),
              ),
            ),
            const SizedBox(width: 8),
            RoundButton(
              icon: Icons.arrow_upward_rounded,
              label: 'Send',
              fill: cs.onSurface,
              onTap: () => _send(_input.text),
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

/// The Ask AI tab: big title, then the chat.
class AiChatPage extends StatelessWidget {
  const AiChatPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, 24, 20, 16),
              child: PageTitle('Ask AI', under: 'Answers from your own expenses, by Gemini'),
            ),
            Expanded(child: AIChatWidget()),
          ]),
        ),
      );
}
