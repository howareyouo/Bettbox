import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/proxies/actions.dart';
import 'package:bett_box/views/proxies/common.dart';
import 'package:bett_box/views/proxies/list.dart';
import 'package:bett_box/views/proxies/tab.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

Color _testHoverColor(BuildContext context) {
  final isDark = context.colorScheme.brightness == Brightness.dark;
  return Colors.black.withValues(alpha: isDark ? 0.3 : 0.09);
}

TextStyle? _metricLabelStyle(BuildContext context, Color? color) {
  return context.textTheme.labelSmall?.copyWith(
    height: 1,
    color: color,
    fontWeight: FontWeight.w600,
  );
}

class _HoverMetricLabel extends StatelessWidget {
  final String label;
  final TextStyle? style;
  final VoidCallback? onTap;

  const _HoverMetricLabel({
    required this.label,
    required this.style,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      widthFactor: 1,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          hoverColor: _testHoverColor(context),
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ),
      ),
    );
  }
}

final _proxyIconMatchersProvider = Provider.autoDispose<List<(RegExp, String)>>(
  (ref) {
    final iconMap = ref.watch(
      proxiesStyleSettingProvider.select((s) => s.iconMap),
    );
    final matchers = <(RegExp, String)>[];
    for (final entry in iconMap.entries) {
      try {
        matchers.add((RegExp(entry.key), entry.value));
      } catch (_) {}
    }
    return matchers;
  },
);

final proxyIconProvider = Provider.autoDispose.family<String, String>((
  ref,
  proxyName,
) {
  if (proxyName.isEmpty) return '';
  final style = ref.watch(
    proxiesStyleSettingProvider.select((s) => s.iconStyle),
  );
  if (style == ProxiesIconStyle.none) return '';

  for (final (pattern, icon) in ref.watch(_proxyIconMatchersProvider)) {
    if (pattern.hasMatch(proxyName)) {
      return icon;
    }
  }

  return ref.watch(
    groupMapProvider.select((map) => map[proxyName]?.icon ?? ''),
  );
});

class ProxyDelayText extends StatelessWidget {
  final Proxy proxy;
  final String? testUrl;
  final bool enableTest;

  const ProxyDelayText({
    super.key,
    required this.proxy,
    this.testUrl,
    this.enableTest = true,
  });

  void _handleTestCurrentDelay() {
    if (isNonTestableProxy(proxy)) return;
    proxyDelayTest(proxy, testUrl);
  }

  @override
  Widget build(BuildContext context) {
    if (isNonTestableProxy(proxy)) {
      return const SizedBox.shrink();
    }
    final labelSmallHeight = globalState.measure.labelSmallHeight;
    return SizedBox(
      height: labelSmallHeight,
      child: Consumer(
        builder: (context, ref, _) {
          final delay = ref.watch(
            getDelayProvider(proxyName: proxy.name, testUrl: testUrl),
          );

          if (delay == 0) {
            final delayAnimation = ref.watch(
              proxiesStyleSettingProvider.select((s) => s.delayAnimation),
            );
            return RepaintBoundary(
              child: SizedBox.square(
                dimension: labelSmallHeight,
                child: DelayAnimation(
                  type: delayAnimation,
                  size: labelSmallHeight,
                  color: context.colorScheme.primary,
                ),
              ),
            );
          }

          if (delay == null) {
            if (!enableTest) return const SizedBox.shrink();
            return Material(
              type: MaterialType.transparency,
              child: InkWell(
                hoverColor: _testHoverColor(context),
                onTap: _handleTestCurrentDelay,
                borderRadius: BorderRadius.circular(4),
                child: SizedBox.square(
                  dimension: labelSmallHeight,
                  child: Icon(
                    context.resolveIcon(Icons.bolt),
                    size: labelSmallHeight,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }

          final textStyle = context.textTheme.labelSmall?.copyWith(
            overflow: TextOverflow.ellipsis,
            fontWeight: FontWeight.w600,
            color: utils.getDelayColor(delay, context.colorScheme),
          );
          final label = delay > 0 ? '$delay ms' : 'Timeout';

          if (!enableTest) return Text(label, style: textStyle);

          return _HoverMetricLabel(
            label: label,
            style: textStyle?.copyWith(height: 1),
            onTap: _handleTestCurrentDelay,
          );
        },
      ),
    );
  }
}

class ProxyCard extends StatelessWidget {
  final String groupName;
  final Proxy proxy;
  final GroupType groupType;
  final ProxyCardType type;
  final String? testUrl;

  const ProxyCard({
    super.key,
    required this.groupName,
    required this.testUrl,
    required this.proxy,
    required this.groupType,
    required this.type,
  });

  Measure get measure => globalState.measure;

  Widget _buildProxyNameWithIcon(
    WidgetRef ref, {
    required Widget nameWidget,
    required bool showMark,
  }) {
    Widget wrapPadding(Widget child) {
      if (showMark) {
        return Padding(padding: const EdgeInsets.only(right: 28), child: child);
      }
      return child;
    }

    if (EmojiText.hasEmoji(proxy.name)) {
      return wrapPadding(nameWidget);
    }

    final subGroupIcon = ref.watch(proxyIconProvider(proxy.name));
    if (subGroupIcon.isEmpty) {
      return wrapPadding(nameWidget);
    }
    return wrapPadding(
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          CommonTargetIcon(src: subGroupIcon, size: measure.bodyMediumHeight),
          const SizedBox(width: 4),
          Flexible(child: nameWidget),
        ],
      ),
    );
  }

  bool _isSelectedProxy(WidgetRef ref) {
    return ref.watch(
      getSelectedProxyNameProvider(groupName)
          .select((name) => name == proxy.name),
    );
  }

  bool _isComputedMatch(WidgetRef ref) {
    return ref.watch(
      getProxyNameProvider(groupName).select((name) => name == proxy.name),
    );
  }

  Widget _buildProxyNameText(BuildContext context) {
    final maxLines = type == ProxyCardType.min ? 1 : 2;
    return SizedBox(
      height: measure.bodyMediumHeight * maxLines,
      child: EmojiText(
        proxy.name,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: context.textTheme.bodyMedium,
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    Widget delayText,
    Widget speedText,
  ) {
    if (type == ProxyCardType.expand) {
      final labelSmallHeight = measure.labelSmallHeight;
      return SizedBox(
        height: labelSmallHeight * 2 + 4,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            SizedBox(
              height: labelSmallHeight,
              child: _ProxyDesc(proxy: proxy),
            ),
            SizedBox(
              height: labelSmallHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 4,
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _ProxyMetaTag(proxy.type),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [speedText, delayText],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final labelSmallStyle = context.textTheme.labelSmall;
    return SizedBox(
      height: measure.bodySmallHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            flex: 1,
            child: TooltipText(
              text: Text(
                proxy.type,
                style: labelSmallStyle?.copyWith(
                  height: 1,
                  overflow: TextOverflow.ellipsis,
                  color: context.colorScheme.onSurfaceVariant.opacity80,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [speedText, delayText],
          ),
        ],
      ),
    );
  }

  Future<void> _changeProxy(WidgetRef ref) async {
    final isComputedSelected = groupType.isComputedSelected;
    final isSelector = groupType == GroupType.Selector;
    if (isComputedSelected || isSelector) {
      final currentProxyName = ref.read(getProxyNameProvider(groupName));
      final nextProxyName = switch (isComputedSelected) {
        true => currentProxyName == proxy.name ? '' : proxy.name,
        false => proxy.name,
      };
      final appController = globalState.appController;
      appController.updateCurrentSelectedMap(groupName, nextProxyName);
      appController.changeProxyDebounce(groupName, nextProxyName);
      return;
    }
    globalState.showNotifier(appLocalizations.notSelectedTip);
  }

  bool get _hasActions {
    return switch (proxy.name.toUpperCase()) {
      'REJECT' || 'REJECT-DROP' || 'PASS' => false,
      _ => proxy.type.toUpperCase() != 'REMATCH',
    };
  }

  VoidCallback? _groupLocatorOf(BuildContext context) {
    final tabView = context.findAncestorStateOfType<ProxiesTabViewState>();
    if (tabView != null) return tabView.groupLocator(proxy.name);
    return context
        .findAncestorStateOfType<ProxiesListViewState>()
        ?.groupLocator(proxy.name);
  }

  void _openActions(BuildContext context, WidgetRef ref, {Offset? position}) {
    showProxyActions(
      context,
      groupName: groupName,
      groupType: groupType,
      proxy: proxy,
      testUrl: testUrl,
      locked:
          groupType.isComputedSelected &&
          ref.read(getProxyNameProvider(groupName)) == proxy.name,
      coreRunning: ref.read(runTimeProvider) != null,
      proxyGroup: ref.read(groupsProvider).getGroup(proxy.name),
      proxyGroupSelected: ref.read(selectedMapProvider)[proxy.name] ?? '',
      onLocateGroup: _groupLocatorOf(context),
      position: position,
    );
  }

  @override
  Widget build(BuildContext context) {
    final delayText = ProxyDelayText(proxy: proxy, testUrl: testUrl);
    final speedText = ProxySpeedText(proxy: proxy);
    final nameTextWidget = _buildProxyNameText(context);
    final footerWidget = _buildFooter(context, delayText, speedText);
    return Consumer(
      builder: (context, ref, _) {
        final isSelected = _isSelectedProxy(ref);
        final hasActions = _hasActions;
        final isComputedMatch =
            groupType.isComputedSelected && _isComputedMatch(ref);
        final isSmartPick =
            isSelected &&
            !isComputedMatch &&
            groupType == GroupType.URLTest &&
            ref.watch(
              proxiesStyleSettingProvider.select(
                (state) => state.delayStability && state.smartTakeover,
              ),
            );
        final proxyNameWidget = _buildProxyNameWithIcon(
          ref,
          nameWidget: nameTextWidget,
          showMark: isComputedMatch || isSmartPick,
        );
        final baseCard = CommonCard(
          radius: 20.0,
          subtle: true,
          elevated: false,
          clipBehavior: Clip.none,
          onPressed: () => _changeProxy(ref),
          onLongPress: hasActions ? () => _openActions(context, ref) : null,
          isSelected: isSelected,
          child: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [proxyNameWidget, footerWidget],
            ),
          ),
        );
        final card = isComputedMatch || isSmartPick
            ? Stack(
                children: [
                  baseCard,
                  Positioned(
                    top: 0,
                    right: 0,
                    child: _ProxyMarkIcon(
                      isComputedMatch
                          ? Icons.lock_outline
                          : Icons.auto_fix_high_outlined,
                    ),
                  ),
                ],
              )
            : baseCard;
        final hoverable = _ProxyHoverScope(child: card);
        if (!hasActions) return hoverable;
        return GestureDetector(
          onSecondaryTapUp: (details) =>
              _openActions(context, ref, position: details.globalPosition),
          child: hoverable,
        );
      },
    );
  }
}

class _ProxyHoverScope extends StatefulWidget {
  final Widget child;

  const _ProxyHoverScope({required this.child});

  static ValueNotifier<bool>? listenableOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_ProxyHoverInherited>()
        ?.notifier;
  }

  @override
  State<_ProxyHoverScope> createState() => _ProxyHoverScopeState();
}

class _ProxyHoverScopeState extends State<_ProxyHoverScope> {
  final _hovered = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      opaque: false,
      onEnter: (_) => _hovered.value = true,
      onExit: (_) => _hovered.value = false,
      child: _ProxyHoverInherited(notifier: _hovered, child: widget.child),
    );
  }
}

class _ProxyHoverInherited extends InheritedWidget {
  final ValueNotifier<bool> notifier;

  const _ProxyHoverInherited({required this.notifier, required super.child});

  @override
  bool updateShouldNotify(covariant _ProxyHoverInherited oldWidget) =>
      notifier != oldWidget.notifier;
}

class ProxySpeedText extends StatelessWidget {
  final Proxy proxy;

  const ProxySpeedText({super.key, required this.proxy});

  @override
  Widget build(BuildContext context) {
    if (isNonTestableProxy(proxy)) return const SizedBox.shrink();
    final labelSmallHeight = globalState.measure.labelSmallHeight;
    return Consumer(
      builder: (context, ref, _) {
        final targetName = ref.watch(
          getProxyCardStateProvider(proxy.name).select((s) => s.proxyName),
        );
        final delayAnimation = ref.watch(
          proxiesStyleSettingProvider.select((s) => s.delayAnimation),
        );
        final hoverListenable = _ProxyHoverScope.listenableOf(context);
        if (hoverListenable == null) {
          return _buildEntry(
            context,
            targetName,
            labelSmallHeight,
            delayAnimation,
            isHovered: false,
          );
        }
        return ValueListenableBuilder<bool>(
          valueListenable: hoverListenable,
          builder: (context, hovered, _) {
            return _buildEntry(
              context,
              targetName,
              labelSmallHeight,
              delayAnimation,
              isHovered: hovered,
            );
          },
        );
      },
    );
  }

  Widget _buildEntry(
    BuildContext context,
    String targetName,
    double labelSmallHeight,
    DelayAnimationType delayAnimation, {
    required bool isHovered,
  }) {
    return AnimatedBuilder(
      animation: speedTestCoordinator,
      builder: (context, _) {
        final entry = speedTestCoordinator.entryOf(targetName);
        final height = labelSmallHeight;
        if (entry == null ||
            (entry.speed == null && !entry.running && !entry.failed)) {
          final showButton = isHovered && !speedTestCoordinator.isTesting;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            width: isHovered ? height + 6 : 0,
            height: height,
            child: AnimatedOpacity(
              opacity: showButton ? 1 : 0,
              duration: const Duration(milliseconds: 120),
              child: IgnorePointer(
                ignoring: !showButton,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    hoverColor: _testHoverColor(context),
                    onTap: () => proxySpeedTest(proxy),
                    borderRadius: BorderRadius.circular(4),
                    child: Center(
                      child: Icon(
                        context.resolveIcon(Icons.speed),
                        size: height * 0.95,
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        final failed = entry.failed && !entry.running;
        final speed = entry.speed;
        if (failed || speed != null) {
          return SizedBox(
            height: height,
            child: _HoverMetricLabel(
              label: failed
                  ? '0 MB/s'
                  : '${TrafficValue(value: speed!.round()).shortShow}/s',
              style: _metricLabelStyle(
                context,
                failed
                    ? utils.getDelayColor(-1, context.colorScheme)
                    : context.colorScheme.primary,
              ),
              onTap: entry.running || speedTestCoordinator.isTesting
                  ? null
                  : () => proxySpeedTest(proxy),
            ),
          );
        }
        return RepaintBoundary(
          child: SizedBox.square(
            dimension: height,
            child: DelayAnimation(
              type: delayAnimation,
              size: height,
              color: context.colorScheme.primary,
            ),
          ),
        );
      },
    );
  }
}

class _ProxyDesc extends ConsumerWidget {
  final Proxy proxy;

  const _ProxyDesc({required this.proxy});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isGroup = ref.watch(
      groupMapProvider.select((map) => map.containsKey(proxy.name)),
    );
    if (!isGroup) return const SizedBox.shrink();
    final selectedName = ref.watch(
      getProxyCardStateProvider(proxy.name).select((s) => s.proxyName),
    );
    if (selectedName.isEmpty) return const SizedBox.shrink();
    return _ProxyMetaTag(selectedName);
  }
}

class _ProxyMetaTag extends StatelessWidget {
  final String text;

  const _ProxyMetaTag(this.text);

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return EmojiText(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.textTheme.labelSmall?.copyWith(
        height: 1,
        color: colorScheme.onSurfaceVariant.opacity80,
        fontWeight: FontWeight.w400,
      ),
    );
  }
}

class _ProxyMarkIcon extends StatelessWidget {
  final IconData icon;

  const _ProxyMarkIcon(this.icon);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      alignment: Alignment.topRight,
      margin: const EdgeInsets.all(8),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colorScheme.secondaryContainer,
        ),
        child: Icon(
          context.resolveIcon(icon),
          size: 18,
          color: colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }
}
