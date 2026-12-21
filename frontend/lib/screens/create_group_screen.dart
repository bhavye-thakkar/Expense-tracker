import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';

class CreateGroupScreen extends StatefulWidget {
  final VoidCallback onGroupCreated;

  const CreateGroupScreen({Key? key, required this.onGroupCreated}) : super(key: key);

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiService = ApiService();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  String? _kind; // 'split' | 'track', asked every time
  bool _isLoading = false;

  static const _kinds = [
    ('split', Icons.call_split_rounded, 'Split bills', 'Like Splitwise: costs are split and you see who owes whom.'),
    ('track', Icons.stacked_bar_chart_rounded, 'Just track', 'Adds up what everyone spends. Nobody owes anyone.'),
  ];

  Future<void> _createGroup() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);
    try {
      await _apiService.createGroup(_nameController.text.trim(),
          kind: _kind!, description: _descriptionController.text.trim());
      widget.onGroupCreated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create the group: $e')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('New group')),
      body: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
          TextFormField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Group name', hintText: 'Goa trip, Flat 302…'),
            validator: (v) => v == null || v.trim().isEmpty ? 'Give the group a name' : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _descriptionController,
            maxLength: 300,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Description (optional)', hintText: 'Rent, bills and groceries'),
          ),
          const SizedBox(height: 24),
          FormField<String>(
            validator: (_) => _kind == null ? 'Pick one' : null,
            builder: (field) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('How does this group work?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
              const SizedBox(height: 12),
              for (final (kind, icon, title, sub) in _kinds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    button: true,
                    selected: _kind == kind,
                    child: Material(
                      color: _kind == kind ? cs.onSurface : Colors.transparent,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                          side: BorderSide(color: _kind == kind ? cs.onSurface : cs.outline)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(24),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _kind = kind);
                          field.didChange(kind);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(children: [
                            Icon(icon, size: 28, color: _kind == kind ? cs.surface : cs.onSurface),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(title,
                                    style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                        color: _kind == kind ? cs.surface : cs.onSurface)),
                                const SizedBox(height: 2),
                                Text(sub,
                                    style: TextStyle(
                                        fontSize: 13, color: _kind == kind ? cs.surface : cs.onSurfaceVariant)),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              if (field.hasError) Text(field.errorText!, style: TextStyle(fontSize: 12, color: cs.error)),
            ]),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: _isLoading ? null : _createGroup,
            child: _isLoading
                ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: cs.surface))
                : const Text('Create group'),
          ),
        ]),
      ),
    );
  }
}
