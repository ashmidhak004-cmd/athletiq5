import 'package:material_ui/material_ui.dart';

import '../../theme/app_colors.dart';

class PositioningCountdownOverlay extends StatelessWidget {
  const PositioningCountdownOverlay({
    super.key,
    required this.seconds,
    required this.isChecking,
    required this.onCancel,
  });

  final int? seconds;
  final bool isChecking;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final content = isChecking
        ? const Column(
            key: ValueKey<String>('positioning-checking'),
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  color: AppColors.electricBlueBright,
                  strokeWidth: 4,
                ),
              ),
              SizedBox(height: 14),
              Text(
                'Checking Position...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          )
        : Text(
            '$seconds',
            key: ValueKey<int?>(seconds),
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 96,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          );

    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.64),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 190,
                height: 190,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.cardNavy.withValues(alpha: 0.96),
                  border: Border.all(
                    color: AppColors.electricBlueBright,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.electricBlue.withValues(alpha: 0.36),
                      blurRadius: 28,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    switchInCurve: Curves.easeOutBack,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: animation,
                        child: child,
                      ),
                    ),
                    child: content,
                  ),
                ),
              ),
              if (!isChecking) ...[
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.white,
                    backgroundColor: AppColors.darkNavy.withValues(alpha: 0.8),
                  ),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('Cancel'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
