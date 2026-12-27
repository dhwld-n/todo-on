import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/providers.dart';
import '../screens/friend_detail_screen.dart';
import '../services/firestore_service.dart';
import '../utils/close_own_route.dart';
import '../utils/display_name.dart';
import 'paper.dart';

/// How I add a friend: find them by ID/nickname, or swap friend codes.
enum AddFriendBy { search, code }

/// My friends, under the friend requests waiting on me. Adding one has
/// its own tab, [AddFriendPane].
class FriendsPane extends ConsumerWidget {
  const FriendsPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followingAsync = ref.watch(followingProvider);
    final incoming =
        ref.watch(friendListsProvider).value?.incoming ?? const <String>[];
    Widget title(String text) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
    );
    Widget tiles(List<String> uids, {bool request = false}) =>
        SliverList.separated(
          itemCount: uids.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) =>
              _FriendTile(uid: uids[index], request: request),
        );
    Widget fill(Widget child) =>
        SliverFillRemaining(hasScrollBody: false, child: Center(child: child));

    return Padding(
      padding: const EdgeInsets.all(20),
      child: CustomScrollView(
        slivers: [
          if (incoming.isNotEmpty) ...[
            title('받은 친구 요청'),
            tiles(incoming, request: true),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
          title('내 친구'),
          followingAsync.when(
            data: (uids) => uids.isEmpty
                ? fill(
                    Text(
                      '아직 친구가 없어요. 친구 추가 탭에서 찾아보세요.',
                      style: TextStyle(color: Theme.of(context).disabledColor),
                    ),
                  )
                : tiles(uids),
            loading: () => fill(const CircularProgressIndicator()),
            error: (e, _) => fill(Text('오류: $e')),
          ),
        ],
      ),
    );
  }
}

/// Adding a friend: by searching an ID/nickname, or by friend code.
class AddFriendPane extends ConsumerStatefulWidget {
  const AddFriendPane({super.key});

  @override
  ConsumerState<AddFriendPane> createState() => _AddFriendPaneState();
}

class _AddFriendPaneState extends ConsumerState<AddFriendPane> {
  var _by = AddFriendBy.search;

  @override
  Widget build(BuildContext context) {
    final myUid = ref.watch(authStateProvider).value?.uid ?? '';
    final outgoing =
        ref.watch(friendListsProvider).value?.outgoing ?? const <String>[];
    final titleStyle = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);

    // Fills the card like the other tabs; scrolls when results run long.
    return SizedBox.expand(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<AddFriendBy>(
                segments: const [
                  ButtonSegment(
                    value: AddFriendBy.search,
                    icon: Icon(Icons.search),
                    label: Text('검색'),
                  ),
                  ButtonSegment(
                    value: AddFriendBy.code,
                    icon: Icon(Icons.key_outlined),
                    label: Text('친구 코드'),
                  ),
                ],
                selected: {_by},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _by = s.first),
              ),
            ),
            const SizedBox(height: 16),
            if (_by == AddFriendBy.search) ...[
              Text('내 아이디', style: titleStyle),
              const SizedBox(height: 8),
              const _MyHandleRow(),
              const SizedBox(height: 20),
              Text('친구 찾기', style: titleStyle),
              const SizedBox(height: 8),
              const _SearchPeople(),
            ] else ...[
              Text(
                '내 친구 코드',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Diary.edge(context),
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        myUid,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.copy_outlined),
                    tooltip: '코드 복사',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: myUid));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('친구 코드를 복사했어요')),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                '코드로 친구 추가',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              _AddFriendRow(myUid: myUid),
            ],
            if (outgoing.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('보낸 요청', style: titleStyle),
              const SizedBox(height: 4),
              for (final uid in outgoing) _SentRequestTile(uid: uid),
            ],
          ],
        ),
      ),
    );
  }
}

/// My ID, or a nudge to make one: without it nobody can find me by search.
class _MyHandleRow extends ConsumerWidget {
  const _MyHandleRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handle = ref.watch(profileDocProvider).value?['handle'] as String?;
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: Diary.edge(context), width: 1.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: handle != null
                ? Text('@$handle', style: const TextStyle(fontSize: 14))
                : Text(
                    '아이디를 만들면 친구가 검색으로 찾을 수 있어요',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).disabledColor,
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => _HandleDialog(current: handle),
          ),
          child: Text(handle == null ? '만들기' : '바꾸기'),
        ),
      ],
    );
  }
}

class _HandleDialog extends ConsumerStatefulWidget {
  final String? current;

  const _HandleDialog({required this.current});

  @override
  ConsumerState<_HandleDialog> createState() => _HandleDialogState();
}

class _HandleDialogState extends ConsumerState<_HandleDialog> {
  late final _controller = TextEditingController(text: widget.current ?? '');
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final handle = normalizeHandle(_controller.text);
    if (handle == null) {
      setState(() => _error = '영어 소문자, 숫자, 점(.), 밑줄(_)로 3~20자');
      return;
    }
    if (handle == widget.current) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final nickname =
        (ref.read(profileDocProvider).value?['nickname'] as String?)?.trim() ??
        '';
    try {
      final ok =
          await ref
              .read(firestoreServiceProvider)
              ?.claimHandle(
                handle,
                oldHandle: widget.current,
                nickname: nickname,
              ) ??
          false;
      if (!mounted) return;
      if (ok) {
        closeOwnRoute(context);
      } else {
        setState(() => _error = '이미 누가 쓰고 있는 아이디예요');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '저장하지 못했어요. 다시 해주세요');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('내 아이디'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          prefixText: '@',
          helperText: '다른 사람과 겹칠 수 없어요',
          errorText: _error,
        ),
        onSubmitted: (_) => _saving ? null : _save(),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class _SearchPeople extends ConsumerStatefulWidget {
  const _SearchPeople();

  @override
  ConsumerState<_SearchPeople> createState() => _SearchPeopleState();
}

class _SearchPeopleState extends ConsumerState<_SearchPeople> {
  final _controller = TextEditingController();
  List<FoundPerson>? _found;
  bool _searching = false;
  final _adding = <String>{};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;
    setState(() => _searching = true);
    try {
      final found =
          await ref.read(firestoreServiceProvider)?.searchPeople(query) ??
          const <FoundPerson>[];
      if (mounted) setState(() => _found = found);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('검색하지 못했어요')));
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _add(FoundPerson person, {required bool accept}) async {
    setState(() => _adding.add(person.uid));
    try {
      await ref.read(firestoreServiceProvider)?.followUser(person.uid);
      if (mounted) {
        final name = _nameOf(person);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(accept ? '$name님과 친구가 됐어요' : '$name님에게 친구 요청을 보냈어요'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('추가에 실패했어요')));
      }
    } finally {
      if (mounted) setState(() => _adding.remove(person.uid));
    }
  }

  Widget _actionFor(
    FoundPerson person,
    List<String> friends,
    FriendLists? lists,
  ) {
    if (friends.contains(person.uid)) return const Text('친구');
    if (lists?.outgoing.contains(person.uid) ?? false) {
      return const Text('요청됨');
    }
    final accept = lists?.incoming.contains(person.uid) ?? false;
    return FilledButton.tonal(
      onPressed: _adding.contains(person.uid)
          ? null
          : () => _add(person, accept: accept),
      child: Text(accept ? '수락' : '친구 요청'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final friends = ref.watch(followingProvider).value ?? const <String>[];
    final lists = ref.watch(friendListsProvider).value;
    final found = _found;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                decoration: const InputDecoration(
                  hintText: '아이디나 닉네임',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _searching ? null : _search(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _searching ? null : _search,
              child: _searching
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('검색'),
            ),
          ],
        ),
        if (found != null && found.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '찾는 사람이 없어요. 아이디를 만든 사람만 검색돼요',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).disabledColor,
              ),
            ),
          ),
        if (found != null && found.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              children: [
                for (final person in found)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: Text(_nameOf(person)),
                    subtitle: Text('@${person.handle}'),
                    trailing: _actionFor(person, friends, lists),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _AddFriendRow extends ConsumerStatefulWidget {
  final String myUid;

  const _AddFriendRow({required this.myUid});

  @override
  ConsumerState<_AddFriendRow> createState() => _AddFriendRowState();
}

class _AddFriendRowState extends ConsumerState<_AddFriendRow> {
  final _controller = TextEditingController();
  bool _adding = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final code = _controller.text.trim();
    if (code.isEmpty) return;
    if (code == widget.myUid) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('자기 자신은 추가할 수 없어요')));
      return;
    }
    setState(() => _adding = true);
    final accept =
        ref.read(friendListsProvider).value?.incoming.contains(code) ?? false;
    try {
      await ref.read(firestoreServiceProvider)?.followUser(code);
      _controller.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(accept ? '친구가 됐어요' : '친구 요청을 보냈어요')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('추가에 실패했어요. 코드를 확인해주세요')));
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            decoration: const InputDecoration(
              hintText: '친구의 코드를 붙여넣으세요',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _adding ? null : _add(),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _adding ? null : _add,
          child: _adding
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('요청'),
        ),
      ],
    );
  }
}

String _nameOf(FoundPerson person) =>
    person.nickname.isEmpty ? '@${person.handle}' : person.nickname;

/// A request I sent that's waiting on them. Their profile is closed until
/// they accept, so the name comes from their public ID card.
class _SentRequestTile extends ConsumerWidget {
  final String uid;

  const _SentRequestTile({required this.uid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(personCardProvider(uid)).value;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(card == null ? displayNameFor(null, uid) : _nameOf(card)),
      subtitle: card == null ? null : Text('@${card.handle}'),
      trailing: TextButton(
        onPressed: () => ref.read(firestoreServiceProvider)?.unfollowUser(uid),
        child: const Text('취소'),
      ),
    );
  }
}

class _FriendTile extends ConsumerWidget {
  final String uid;

  /// Someone who added me, waiting on my answer.
  final bool request;

  const _FriendTile({required this.uid, this.request = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(friendProfileProvider(uid));
    final profile = profileAsync.value;
    final displayText = displayNameFor(profile, uid);
    final bio = (profile?['bio'] as String?)?.trim();
    final handle = profile?['handle'] as String?;
    // Who's asking matters more than their bio.
    final subtitle = request
        ? (handle == null ? null : '@$handle')
        : (bio == null || bio.isEmpty ? null : bio);
    final photoBase64 = profile?['photoBase64'] as String?;

    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: inkCardShape(context),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: InkAvatar(
          radius: 20,
          image: photoBase64 != null
              ? MemoryImage(base64Decode(photoBase64))
              : null,
          initial: displayText.isNotEmpty ? displayText[0] : '?',
        ),
        title: Text(displayText),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: request
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: '거절',
                    onPressed: () =>
                        ref.read(firestoreServiceProvider)?.unfollowUser(uid),
                  ),
                  IconButton.filledTonal(
                    icon: const Icon(Icons.check, size: 18),
                    tooltip: '수락',
                    onPressed: () =>
                        ref.read(firestoreServiceProvider)?.followUser(uid),
                  ),
                ],
              )
            : IconButton(
                icon: const Icon(Icons.person_remove_outlined, size: 18),
                tooltip: '친구 삭제',
                onPressed: () =>
                    ref.read(firestoreServiceProvider)?.unfollowUser(uid),
              ),
        onTap: request
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => FriendDetailScreen(uid: uid)),
              ),
      ),
    );
  }
}
