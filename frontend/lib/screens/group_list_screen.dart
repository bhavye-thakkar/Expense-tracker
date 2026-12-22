import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/group.dart';
import '../services/api_service.dart';
import '../theme.dart';
import 'create_group_screen.dart';
import 'join_group_screen.dart';
import 'group_detail_screen.dart';

class GroupListScreen extends StatefulWidget {
  const GroupListScreen({Key? key}) : super(key: key);

  @override
  _GroupListScreenState createState() => _GroupListScreenState();
}

class _GroupListScreenState extends State<GroupListScreen> {
  final ApiService _apiService = ApiService();
  List<Group> _groups = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadGroups();
  }

  Future<void> _loadGroups() async {
    setState(() => _isLoading = true);
    try {
      final groups = await _apiService.getUserGroups();
      if (mounted) setState(() => _groups = groups);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load groups: $e')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _navigateToCreateGroup() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CreateGroupScreen(
          onGroupCreated: _loadGroups,
        ),
      ),
    );
  }

  void _navigateToJoinGroup() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => JoinGroupScreen(
          onGroupJoined: _loadGroups,
        ),
      ),
    );
  }

  Future<void> _navigateToGroupDetail(Group group) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => GroupDetailScreen(
          group: group,
          onEdited: (g) => setState(() {
            final i = _groups.indexWhere((x) => x.id == g.id);
            if (i >= 0) _groups[i] = g;
          }),
        ),
      ),
    );
    final index = _groups.indexWhere((x) => x.id == group.id); // by id: an edit swapped in a new Group
    if (result == 'left' && index >= 0 && mounted) {
      final gone = _groups[index];
      setState(() => _groups.removeAt(index));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('You left "${gone.name}"')));
      return;
    }
    if (result == 'deleted') _remove(group);
  }

  /// Hides a group at once; it's deleted for everyone only if Undo isn't tapped.
  void _remove(Group group) {
    final index = _groups.indexWhere((x) => x.id == group.id);
    if (index < 0 || !mounted) return;
    final gone = _groups[index];
    setState(() => _groups.removeAt(index));
    showUndo(context, '"${gone.name}" deleted',
        undo: () {
          if (mounted) setState(() => _groups.insert(index.clamp(0, _groups.length), gone));
        },
        commit: () => _apiService.deleteGroup(gone.id));
  }

  /// The ⋮ on a group its maker sees: Edit and Delete without opening it.
  void _menu(Group group) => showEditDelete(context,
      title: group.name,
      subtitle: group.description.isEmpty ? null : group.description,
      onEdit: () async {
        final g = await editGroup(context, group);
        final i = _groups.indexWhere((x) => x.id == group.id);
        if (g != null && i >= 0 && mounted) setState(() => _groups[i] = g);
      },
      onDelete: () async {
        if (await confirmDeleteGroup(context, group)) _remove(group);
      });

  static const _colors = [blockIndigo, blockForest, blockSalmon, blockPeriwinkle, blockAmber, blockLavender, blockLime];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget action(Color color, IconData icon, String title, String sub, VoidCallback onTap) => Expanded(
          child: Block(
            color: color,
            onTap: onTap,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              IconRing(icon),
              const SizedBox(height: 24),
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
              const SizedBox(height: 2),
              Text(sub,
                  style: TextStyle(
                      fontSize: 13, color: color == blockLime ? Bento.ink.withOpacity(.7) : cs.onSurfaceVariant)),
            ]),
          ),
        );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: cs.onSurface,
          onRefresh: _loadGroups,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: EdgeInsets.fromLTRB(20, 24, 20, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              const PageTitle('Groups', under: 'Split costs with friends'),
              const SizedBox(height: 20),
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  action(blockLime, Icons.group_add_outlined, 'New group', 'Start one, invite people',
                      _navigateToCreateGroup),
                  const SizedBox(width: 12),
                  action(blockPeriwinkle, Icons.search_rounded, 'Join a group', 'Find one by name', _navigateToJoinGroup),
                ]),
              ),
              const SizedBox(height: 28),
              Text('Your groups', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              if (_isLoading)
                const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              else if (_groups.isEmpty)
                Text('You are not in any group yet.', style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant))
              else
                for (var i = 0; i < _groups.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Block(
                      color: _colors[i % _colors.length],
                      onTap: () => _navigateToGroupDetail(_groups[i]),
                      child: Row(children: [
                        const IconRing(Icons.groups_outlined),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(_groups[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -.3)),
                            const SizedBox(height: 2),
                            Text('${_groups[i].splits ? 'Split bills' : 'Just track'} · '
                                'created ${DateFormat('d MMM yyyy').format(_groups[i].createdAt)}',
                                style: TextStyle(
                                    fontSize: 13,
                                    color: _colors[i % _colors.length] == blockLime
                                        ? Bento.ink.withOpacity(.7)
                                        : cs.onSurfaceVariant)),
                          ]),
                        ),
                        if (_groups[i].createdBy == _apiService.me?['id'])
                          IconButton(
                            tooltip: 'Edit or delete ${_groups[i].name}',
                            icon: const Icon(Icons.more_vert_rounded),
                            onPressed: () => _menu(_groups[i]),
                          )
                        else
                          const Icon(Icons.north_east_rounded),
                      ]),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
