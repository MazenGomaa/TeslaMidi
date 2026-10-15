/// The safety rail on every screen (docs/design.md §4–5): one Arm switch and
/// a big Stop. Armed turns the rail hazard orange.
library;

import 'package:flutter/material.dart';

import '../output/arm_controller.dart';
import 'theme.dart';

class SafetyRail extends StatelessWidget {
  final ArmController arm;

  /// Stops all output at once and disarms (player and live).
  final VoidCallback onStop;

  const SafetyRail({super.key, required this.arm, required this.onStop});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: arm,
      builder: (context, _) {
        final armed = arm.armed;
        return Container(
          color: armed ? Tokens.hazard : Tokens.panel,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Material(
                  color: armed ? Tokens.hazard : Tokens.control,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Tokens.bigRadius),
                    side: BorderSide(
                      color: armed ? Tokens.onHazard : Tokens.divider,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const Key('arm'),
                    onTap: () =>
                        armed ? arm.disarm('Disarmed by you.') : arm.arm(),
                    child: SizedBox(
                      height: 64,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            IgnorePointer(
                              child: Switch(
                                value: armed,
                                onChanged: (_) {},
                                thumbColor: WidgetStatePropertyAll(
                                  armed ? Tokens.hazard : Tokens.legendDim,
                                ),
                                trackColor: WidgetStatePropertyAll(
                                  armed ? Tokens.onHazard : Tokens.panel,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    armed ? 'Armed' : 'Disarmed',
                                    key: const Key('armState'),
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      color: armed
                                          ? Tokens.onHazard
                                          : Tokens.legend,
                                    ),
                                  ),
                                  Text(
                                    armed
                                        ? 'Can reach the coil'
                                        : (arm.disarmReason ??
                                              'Nothing is output until you arm.'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: armed
                                          ? Tokens.onHazard
                                          : Tokens.legendDim,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 120,
                height: 64,
                child: FilledButton(
                  key: const Key('stop'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Tokens.stopRed,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Tokens.bigRadius),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Barlow',
                      fontSize: 25,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  // Always enabled: Stop must work in every state.
                  onPressed: onStop,
                  child: const Text('Stop'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
