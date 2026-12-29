import 'package:flutter/material.dart';

import 'models.dart';
import 'utils.dart';

/// The same bundled store mark is used in the app, authentication screen, and
/// side menu; platform launcher icons are generated from this asset as well.
class StoreLogo extends StatelessWidget {
  const StoreLogo({super.key, this.size = 40, this.circular = false});

  final double size;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      'assets/images/store_icon.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      semanticLabel: 'أيقونة سوبر ماركت',
      errorBuilder: (context, error, stackTrace) => Container(
        width: size,
        height: size,
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Icon(
          Icons.storefront,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    if (circular) {
      return ClipOval(
        child: SizedBox(width: size, height: size, child: image),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: image,
    );
  }
}

class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
    this.subtitle,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color? color;
  final String? subtitle;

  static const double cardHeight = 76;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return SizedBox(
      height: cardHeight,
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerHighest,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: <Widget>[
              CircleAvatar(
                radius: 16,
                backgroundColor: c.withOpacity(0.15),
                child: Icon(icon, color: c, size: 18),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontSize: 11,
                          ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(fontSize: 10),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 48, color: scheme.outline),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

/// Compact action without a Card/container background.
class ActionTile extends StatelessWidget {
  const ActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 36,
              height: 36,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: <Widget>[
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: c.withOpacity(0.15),
                    child: Icon(icon, color: c, size: 19),
                  ),
                  if (badge > 0)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 18,
                          minHeight: 18,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.error,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: scheme.onError,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small, fixed-size action for the top bar. The badge is positioned over
/// the button so it never changes the button's footprint or its alignment.
class TopBarActionButton extends StatelessWidget {
  const TopBarActionButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon,
    this.iconAsset,
    this.iconColor,
    this.badge = 0,
  });

  static const double buttonSize = 36;

  final String tooltip;
  final VoidCallback onPressed;
  final IconData? icon;
  final String? iconAsset;
  final Color? iconColor;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = iconColor ?? scheme.onPrimaryContainer;
    final Widget content;
    if (iconAsset != null) {
      content = ColorFiltered(
        colorFilter: ColorFilter.mode(foreground, BlendMode.srcIn),
        child: Image.asset(
          iconAsset!,
          width: 20,
          height: 20,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => Icon(
            icon ?? Icons.circle_outlined,
            size: 20,
            color: foreground,
          ),
        ),
      );
    } else {
      content = Icon(
        icon ?? Icons.circle_outlined,
        size: 20,
        color: foreground,
      );
    }

    return SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            iconSize: 20,
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              backgroundColor: scheme.primaryContainer,
              foregroundColor: foreground,
              minimumSize: const Size(buttonSize, buttonSize),
              maximumSize: const Size(buttonSize, buttonSize),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: content,
          ),
          if (badge > 0)
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                key: ValueKey<String>('top-bar-badge-$badge'),
                constraints: const BoxConstraints(
                  minWidth: 18,
                  minHeight: 18,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 3,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: scheme.error,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: scheme.surface, width: 1),
                ),
                child: Text(
                  '$badge',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onError,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    height: 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Top-bar notifications action with the unread count from AppState.
class NotificationTopBarButton extends StatelessWidget {
  const NotificationTopBarButton({
    super.key,
    required this.unreadCount,
    required this.onPressed,
  });

  final int unreadCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TopBarActionButton(
      key: const ValueKey<String>('notifications-button'),
      tooltip: unreadCount == 0
          ? 'الإشعارات'
          : 'الإشعارات — $unreadCount غير مقروءة',
      icon: Icons.notifications_none,
      badge: unreadCount,
      onPressed: onPressed,
    );
  }
}

class ActionGrid extends StatelessWidget {
  const ActionGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: children.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisExtent: 56,
        mainAxisSpacing: 2,
        crossAxisSpacing: 6,
      ),
      itemBuilder: (context, index) => children[index],
    );
  }
}

/// Green for new pending invoices; gray after confirmation or 24 hours.
class OrderNumberAvatar extends StatelessWidget {
  const OrderNumberAvatar(this.order, {super.key, this.radius = 18});

  final OrderRow order;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = isOrderNumberMuted(order);
    return CircleAvatar(
      radius: radius,
      backgroundColor: muted
          ? scheme.outlineVariant
          : const Color(0xFF2E7D32),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Text(
            '${order.orderNumber}',
            maxLines: 1,
            style: TextStyle(
              color: muted ? scheme.onSurfaceVariant : Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}
