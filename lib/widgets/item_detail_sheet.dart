import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../models/component.dart';
import '../providers/theme_provider.dart';
import '../providers/viewmodels/armoury_viewmodel.dart';
import '../providers/viewmodels/auth_viewmodel.dart';
import 'component_image_view.dart';
import 'new_component_sheet.dart';
import 'terminal_button.dart';

/// The dedicated Item Window screen / inspector modal.
///
/// Features:
/// - Optical glass background container with specular bevels
/// - Clean square image frame with uncropped photo display
/// - Technical specification readout and tags
/// - Stock quantity controls
/// - Space reassignment actions and record purge
class ItemDetailSheet extends ConsumerWidget {
  final Component component;
  final ValueChanged<Component> onUpdate;
  final ValueChanged<int> onAdjustQuantity;
  final ValueChanged<String> onDelete;
  final ValueChanged<Component>? onEdit;

  const ItemDetailSheet({
    super.key,
    required this.component,
    required this.onUpdate,
    required this.onAdjustQuantity,
    required this.onDelete,
    this.onEdit,
  });

  static Future<void> show(
    BuildContext context, {
    required Component component,
    required ValueChanged<Component> onUpdate,
    required ValueChanged<int> onAdjustQuantity,
    required ValueChanged<String> onDelete,
    ValueChanged<Component>? onEdit,
  }) {
    final isLight = AppColors.isLight;
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: isLight ? const Color(0x35000000) : const Color(0x90000000),
      builder: (_) => ItemDetailSheet(
        component: component,
        onUpdate: onUpdate,
        onAdjustQuantity: onAdjustQuantity,
        onDelete: onDelete,
        onEdit: onEdit,
      ),
    );
  }

  bool get _hasImage =>
      component.image != null &&
      component.image!.isNotEmpty &&
      component.image!.toLowerCase() != 'none';

  String _formatTimestamp(String value) {
    final date = DateTime.tryParse(value);
    if (date == null) return value;
    final local = date.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    return '${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} ${hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')} ${local.hour >= 12 ? 'PM' : 'AM'}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLight = ref.watch(themeProvider);
    final canEdit = ref.watch(authViewModelProvider).canEdit;
    final quantity = ref.watch(
      armouryViewModelProvider.select((inventory) {
        for (final item in inventory.value?.items ?? const <Component>[]) {
          if (item.id == component.id) return item.qty;
        }
        return component.qty;
      }),
    );
    final systemBottom = MediaQuery.of(context).viewPadding.bottom;
    final isButtonNav = systemBottom > 24.0;
    final bottomInset = isButtonNav
        ? systemBottom
        : (systemBottom > 0 ? systemBottom : 12.0);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      child: Container(
        decoration: BoxDecoration(
          gradient: isLight
              ? const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFFFFFFF),
                    Color(0xFFF8FAFC),
                    Color(0xFFF1F5F9),
                  ],
                )
              : const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xF606090D), // Smoked dark obsidian top
                    Color(0xFA020406), // Rich OLED dark crystal body
                    Color(0xFF000000), // Pure OLED black bottom
                  ],
                  stops: [0.0, 0.35, 1.0],
                ),
          border: Border(
            top: BorderSide(
              color: isLight
                  ? const Color(0xFFCBD5E1)
                  : const Color(0x60FFFFFF),
              width: 1.0,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: isLight
                  ? const Color(0x20000000)
                  : const Color(0xDD000000),
              blurRadius: 36,
              offset: const Offset(0, -8),
            ),
          ],
        ),
        padding: EdgeInsets.only(
          top: 14,
          left: 16,
          right: 16,
          bottom: bottomInset + 12,
        ),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      '[${component.namespace.keyName.toUpperCase()}]',
                      style: AppTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.dim,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      component.category.toUpperCase(),
                      style: AppTypography.caption(color: AppColors.dim),
                    ),
                  ],
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.all(4.0),
                    child: Text(
                      '[✕]',
                      style: AppTypography.mono(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: AppColors.fg,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(height: 1, color: AppColors.dividerLine),
            const SizedBox(height: 12),

            // Scrollable Content
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  // Square Image Frame
                  if (_hasImage) ...[
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 280,
                          maxHeight: 280,
                        ),
                        child: AspectRatio(
                          aspectRatio: 1.0,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: isLight
                                      ? const Color(0xFFF1F5F9)
                                      : const Color(0x12FFFFFF),
                                  border: Border.all(
                                    color: isLight
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0x40FFFFFF),
                                    width: 1,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                  boxShadow: [
                                    BoxShadow(
                                      color: isLight
                                          ? const Color(0x15000000)
                                          : const Color(0x50000000),
                                      blurRadius: 14,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: ComponentImageView(
                                    imageSource: component.image,
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    height: double.infinity,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  // Component title and last CRUD timestamps
                  Text(
                    component.name,
                    style: AppTypography.title(color: AppColors.fg),
                  ),
                  const SizedBox(height: 4),
                  if (component.subcategory.trim().isNotEmpty)
                    Text(
                      component.subcategory,
                      style: AppTypography.caption(color: AppColors.dim),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'CREATED ${_formatTimestamp(component.created)}  ·  UPDATED ${_formatTimestamp(component.updated)}',
                    style: AppTypography.caption(color: AppColors.dim),
                  ),
                  const SizedBox(height: 10),
                  Container(height: 1, color: AppColors.dividerLine),
                  const SizedBox(height: 10),

                  // Description (Hide if empty)
                  if (component.desc.trim().isNotEmpty) ...[
                    Text(
                      component.desc,
                      style: AppTypography.body(color: AppColors.fg),
                    ),
                    const SizedBox(height: 10),
                  ],

                  // Technical Specifications (Hide if empty)
                  if (component.specs.trim().isNotEmpty) ...[
                    Text(
                      'SPECIFICATION:',
                      style: AppTypography.caption(color: AppColors.dim),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      component.specs,
                      style: AppTypography.mono(
                        fontSize: 12,
                        color: AppColors.fg,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  // Location (Hide if empty) & Quantity Controls
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (component.location.trim().isNotEmpty)
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'LOCATION:',
                                style: AppTypography.caption(
                                  color: AppColors.dim,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                component.location,
                                style: AppTypography.mono(
                                  fontSize: 12,
                                  color: AppColors.fg,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        const Spacer(),
                      Row(
                        children: [
                          Text(
                            'QTY: $quantity',
                            style: AppTypography.mono(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: AppColors.fg,
                            ),
                          ),
                          const SizedBox(width: 8),
                          TerminalButton(
                            label: '-',
                            compact: true,
                            onPressed: canEdit && quantity > 0
                                ? () => onAdjustQuantity(-1)
                                : null,
                          ),
                          const SizedBox(width: 4),
                          TerminalButton(
                            label: '+',
                            compact: true,
                            onPressed: canEdit
                                ? () => onAdjustQuantity(1)
                                : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Tags
                  if (component.tags.isNotEmpty) ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: component.tags.map((tag) {
                        return Text(
                          '#$tag',
                          style: AppTypography.caption(color: AppColors.dim),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                  ],

                  Container(height: 1, color: AppColors.dividerLine),
                  const SizedBox(height: 12),

                  // Relocate & Purge Actions
                  if (canEdit)
                    Row(
                      children: [
                        Text(
                          'MOVE:',
                          style: AppTypography.caption(color: AppColors.dim),
                        ),
                        const SizedBox(width: 6),
                        ...ComponentNamespace.values
                            .where((ns) => ns != component.namespace)
                            .map((ns) {
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: TerminalButton(
                                  label: ns.keyName.toUpperCase(),
                                  compact: true,
                                  variant: TerminalButtonVariant.subtle,
                                  onPressed: () {
                                    onUpdate(component.copyWith(namespace: ns));
                                    Navigator.of(context).pop();
                                  },
                                ),
                              );
                            }),
                        const Spacer(),
                      ],
                    ),
                  const SizedBox(height: 12),

                  // Modify Details Button
                  if (canEdit)
                    SizedBox(
                      width: double.infinity,
                      child: TerminalButton(
                        label: '✎ MODIFY COMPONENT DETAILS',
                        variant: TerminalButtonVariant.primary,
                        onPressed: () {
                          Navigator.of(context).pop();
                          if (onEdit != null) {
                            onEdit!(component);
                          } else {
                            NewComponentSheet.showEdit(
                              context,
                              component: component,
                              onUpdate: (changes) async => await ref
                                  .read(armouryViewModelProvider.notifier)
                                  .updateComponent(component.id, changes),
                              onDelete: (id) async => onDelete(id),
                            );
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
