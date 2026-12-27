import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../providers/providers.dart';
import '../utils/close_own_route.dart';
import 'paper.dart';
import 'manage_categories_sheet.dart' show kCategoryColors;
import 'photo_crop_dialog.dart';

Color _colorFor(String seed) {
  final hash = seed.codeUnits.fold<int>(0, (acc, c) => acc + c);
  return Color(kCategoryColors[hash % kCategoryColors.length]);
}

class ProfileHeader extends ConsumerWidget {
  const ProfileHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userAsync = ref.watch(userProfileProvider);
    final profileAsync = ref.watch(profileDocProvider);
    final user = userAsync.value;
    final profile = profileAsync.value;
    final nickname = user?.displayName?.trim();
    final displayText = (nickname != null && nickname.isNotEmpty)
        ? nickname
        : (user?.email?.split('@').first ?? '사용자');
    final bio = (profile?['bio'] as String?)?.trim();
    final photoBase64 = profile?['photoBase64'] as String?;
    final initial = displayText.isNotEmpty ? displayText[0] : '?';

    final card = Paper(
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showDialog(
            context: context,
            builder: (_) => _EditProfileDialog(
              initialNickname: displayText,
              initialBio: bio ?? '',
              initialPhotoBase64: photoBase64,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
            child: Row(
              children: [
                photoBase64 != null
                    ? CircleAvatar(
                        radius: 22,
                        backgroundImage: MemoryImage(base64Decode(photoBase64)),
                      )
                    : Paper(
                        small: true,
                        shape: BoxShape.circle,
                        width: 44,
                        height: 44,
                        child: Center(
                          child: Text(
                            initial,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayText,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'GriunFromsol',
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      if (bio != null && bio.isNotEmpty)
                        Text(
                          bio,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).disabledColor,
                              ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: Theme.of(context).disabledColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Room above for the tape: the card sits first in a scroll view (or a
    // column under the app bar) that clips anything poking out of it.
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          card,
          Positioned(
            top: -9,
            left: 34,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: -0.05,
                child: Container(
                  width: 74,
                  height: 18,
                  color: Diary.edge(context).withValues(alpha: 0.22),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditProfileDialog extends ConsumerStatefulWidget {
  final String initialNickname;
  final String initialBio;
  final String? initialPhotoBase64;

  const _EditProfileDialog({
    required this.initialNickname,
    required this.initialBio,
    required this.initialPhotoBase64,
  });

  @override
  ConsumerState<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends ConsumerState<_EditProfileDialog> {
  late final TextEditingController _nicknameController;
  late final TextEditingController _bioController;
  String? _photoBase64;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nicknameController = TextEditingController(text: widget.initialNickname);
    _bioController = TextEditingController(text: widget.initialBio);
    _photoBase64 = widget.initialPhotoBase64;
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final file = await FilePicker.pickFile(type: FileType.image);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null || !mounted) return;
    final cropped = await showPhotoCropDialog(context, decoded);
    if (cropped == null) return;
    final resized = img.copyResize(cropped, width: 256, height: 256);
    final jpeg = img.encodeJpg(resized, quality: 82);
    setState(() => _photoBase64 = base64Encode(Uint8List.fromList(jpeg)));
  }

  Future<void> _save() async {
    final nickname = _nicknameController.text.trim();
    if (nickname.isEmpty) return;
    setState(() => _saving = true);
    await ref.read(authServiceProvider).updateDisplayName(nickname);
    await ref
        .read(firestoreServiceProvider)
        ?.saveProfile(
          nickname: nickname,
          bio: _bioController.text.trim(),
          photoBase64: _photoBase64,
        );
    if (mounted) closeOwnRoute(context);
  }

  @override
  Widget build(BuildContext context) {
    final avatarColor = _colorFor(_nicknameController.text);
    return AlertDialog(
      title: const Text('프로필 수정'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: GestureDetector(
                onTap: _pickPhoto,
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    CircleAvatar(
                      radius: 36,
                      backgroundColor: avatarColor,
                      backgroundImage: _photoBase64 != null
                          ? MemoryImage(base64Decode(_photoBase64!))
                          : null,
                      child: _photoBase64 == null
                          ? Text(
                              _nicknameController.text.isNotEmpty
                                  ? _nicknameController.text[0]
                                  : '?',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                              ),
                            )
                          : null,
                    ),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.surface,
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        Icons.camera_alt,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nicknameController,
              decoration: const InputDecoration(labelText: '닉네임'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bioController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '자기소개',
                alignLabelWithHint: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('저장'),
        ),
      ],
    );
  }
}
