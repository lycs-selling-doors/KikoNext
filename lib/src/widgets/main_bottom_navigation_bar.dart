import 'package:flutter/material.dart';
import 'package:real_liquid_glass/real_liquid_glass.dart';

import '../utils/kiko_next_palette.dart';
import 'liquid_glass_layout.dart';

class MainBottomNavigationBar extends StatelessWidget {
  const MainBottomNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.miniPlayer = const SizedBox.shrink(),
    this.liquidGlass = false,
    this.fallbackGlassTransparency = 0.4,
    this.showUpdateBadge = false,
    this.onLayoutExtentChanged,
  });

  static const double navigationBarHeight = 58;

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;
  final Widget miniPlayer;
  final bool liquidGlass;
  final double fallbackGlassTransparency;
  final bool showUpdateBadge;
  final ValueChanged<double>? onLayoutExtentChanged;

  @override
  Widget build(BuildContext context) {
    if (liquidGlass) {
      return _LiquidGlassBottomNavigation(
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
        destinations: destinations,
        miniPlayer: miniPlayer,
        fallbackGlassTransparency: fallbackGlassTransparency,
        showUpdateBadge: showUpdateBadge,
        onLayoutExtentChanged: onLayoutExtentChanged,
      );
    }

    final p = context.kikoPalette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        miniPlayer,
        DecoratedBox(
          decoration: BoxDecoration(
            color: p.tabbar,
            border: Border(top: BorderSide(color: p.border, width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: navigationBarHeight,
              child: Row(
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    Expanded(
                      child: _StudioNavTab(
                        destination: destinations[i],
                        selected: i == selectedIndex,
                        palette: p,
                        onTap: () => onDestinationSelected(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StudioNavTab extends StatelessWidget {
  const _StudioNavTab({
    required this.destination,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final KikoNextPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? palette.accent : palette.dim;
    final iconWidget = selected
        ? (destination.selectedIcon ?? destination.icon)
        : destination.icon;

    return InkWell(
      onTap: onTap,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Semantics(
        selected: selected,
        label: destination.label,
        button: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
                decoration: BoxDecoration(
                  color: selected
                      ? palette.accent.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: IconTheme(
                  data: IconThemeData(size: 20, color: color),
                  child: iconWidget,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiquidGlassBottomNavigation extends StatelessWidget {
  const _LiquidGlassBottomNavigation({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
    required this.miniPlayer,
    required this.fallbackGlassTransparency,
    required this.showUpdateBadge,
    required this.onLayoutExtentChanged,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<NavigationDestination> destinations;
  final Widget miniPlayer;
  final double fallbackGlassTransparency;
  final bool showUpdateBadge;
  final ValueChanged<double>? onLayoutExtentChanged;

  static const _items = [
    (
      icon: Icons.explore_outlined,
      selectedIcon: Icons.explore,
      sfSymbol: 'sparkles',
      selectedSfSymbol: 'sparkles',
    ),
    (
      icon: Icons.graphic_eq_outlined,
      selectedIcon: Icons.graphic_eq,
      sfSymbol: 'waveform',
      selectedSfSymbol: 'waveform',
    ),
    (
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music,
      sfSymbol: 'music.note.list',
      selectedSfSymbol: 'music.note.list',
    ),
    (
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune,
      sfSymbol: 'slider.horizontal.3',
      selectedSfSymbol: 'slider.horizontal.3',
    ),
  ];

  List<LiquidGlassBarItem> _itemsForDestinations() {
    return [
      for (var index = 0; index < destinations.length; index++)
        LiquidGlassBarItem(
          icon: index < _items.length
              ? _items[index].icon
              : Icons.circle_outlined,
          selectedIcon: index < _items.length
              ? _items[index].selectedIcon
              : Icons.circle,
          sfSymbol: index < _items.length ? _items[index].sfSymbol : 'circle',
          selectedSfSymbol: index < _items.length
              ? _items[index].selectedSfSymbol
              : 'circle.fill',
          label: destinations[index].label,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final navigationBarHeight = LiquidGlassLayout.navigationBarHeight(context);
    return LiquidGlassDockExtentReporter(
      onChanged: onLayoutExtentChanged ?? (_) {},
      child: Padding(
        padding: EdgeInsets.only(
          bottom: LiquidGlassLayout.dockBottomInset(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: miniPlayer,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                LiquidGlassLayout.horizontalPadding,
                LiquidGlassLayout.verticalPadding,
                LiquidGlassLayout.horizontalPadding,
                LiquidGlassLayout.navigationBarBottomPadding,
              ),
              child: SizedBox(
                height: navigationBarHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final expansion = LiquidGlassLayout.nativeTabBarExpansion(
                      context,
                    );
                    final barWidth = constraints.maxWidth + expansion * 2;
                    final bar = ClipRRect(
                      borderRadius: BorderRadius.circular(
                        navigationBarHeight / 2,
                      ),
                      child: SizedBox(
                        width: barWidth,
                        child: LiquidGlassBottomBar(
                          items: _itemsForDestinations(),
                          currentIndex: selectedIndex,
                          onTap: onDestinationSelected,
                          height: navigationBarHeight,
                          showLabels: true,
                          tint: Theme.of(context).colorScheme.primary,
                          fallbackIntensity: fallbackGlassTransparency,
                        ),
                      ),
                    );

                    final expandedBar = expansion == 0
                        ? bar
                        : OverflowBox(
                            minWidth: barWidth,
                            maxWidth: barWidth,
                            minHeight: navigationBarHeight,
                            maxHeight: navigationBarHeight,
                            alignment: Alignment.center,
                            child: bar,
                          );

                    if (!showUpdateBadge || destinations.isEmpty) {
                      return expandedBar;
                    }

                    final itemWidth = barWidth / destinations.length;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        expandedBar,
                        Positioned(
                          top: 10,
                          left: itemWidth * (destinations.length - 0.5) - 4,
                          child: IgnorePointer(
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.error,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Theme.of(context).colorScheme.surface,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
