/// The current profile as a chip; tap to pick another (player and live).
library;

import 'package:flutter/material.dart';

import '../../../core/profile/profile.dart';
import '../../player/player_controller.dart';
import '../theme.dart';

class ProfileChip extends StatelessWidget {
  final PlayerController player;
  final bool enabled;
  const ProfileChip({super.key, required this.player, this.enabled = true});

  @override
  Widget build(BuildContext context) {
    final p = player.profile;
    return PopupMenuButton<Profile>(
      key: const Key('profile'),
      enabled: enabled,
      tooltip: 'Profile',
      initialValue: p,
      onSelected: player.selectProfile,
      itemBuilder: (_) => [
        for (final x in player.profiles)
          CheckedPopupMenuItem(
            value: x,
            checked: identical(x, p),
            child: Text(x.name),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(maxWidth: 220),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Tokens.control,
          borderRadius: BorderRadius.circular(Tokens.radius),
          border: Border.all(color: Tokens.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                p.name,
                key: const Key('profileName'),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
      ),
    );
  }
}
