import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/workspace_controller.dart';
import '../services/library_repository.dart';
import '../widgets/capture_notification_overlay.dart';
import '../widgets/image_export_actions.dart';
import '../widgets/synchronized_compare_view.dart';
import 'library_screen.dart';
import 'settings_screen.dart';
import 'workspace_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.pickDirectoryOverride,
    this.safWriterOverride,
    this.captureNotificationDuration = const Duration(seconds: 8),
    this.captureRouteObserver,
  });

  final WorkspaceController controller;
  final PickDirectoryCallback? pickDirectoryOverride;
  final SafFileWriter? safWriterOverride;
  final Duration captureNotificationDuration;
  final CaptureOverlayRouteObserver? captureRouteObserver;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedTab = 0;
  bool _isWorkspaceFocusMode = false;
  late bool _isInitialized;
  late int _lastWorkspaceNavigationSeq;
  late bool _isInteractionBusy;
  late bool _isAdvancedMode;
  bool _isSettingsDirty = false;
  bool _isConfirmingExit = false;
  int _exitConfirmSeq = 0;
  SettingsBackGuard? _settingsBackGuard;
  VoidCallback? _exitWorkspaceFocusCallback;
  bool _pendingFocusResetScheduled = false;

  @override
  void initState() {
    super.initState();
    _isInitialized = widget.controller.isInitialized;
    _lastWorkspaceNavigationSeq = widget.controller.workspaceNavigationSeq;
    _isInteractionBusy = widget.controller.isInteractionBusy;
    _isAdvancedMode = widget.controller.isAdvancedMode;
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _isInitialized = widget.controller.isInitialized;
      _lastWorkspaceNavigationSeq = widget.controller.workspaceNavigationSeq;
      _isInteractionBusy = widget.controller.isInteractionBusy;
      _isAdvancedMode = widget.controller.isAdvancedMode;
      _exitConfirmSeq++;
      _isConfirmingExit = false;
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final nextInit = widget.controller.isInitialized;
    final nextNavSeq = widget.controller.workspaceNavigationSeq;
    final nextBusy = widget.controller.isInteractionBusy;
    final nextAdvanced = widget.controller.isAdvancedMode;
    if (nextInit != _isInitialized ||
        nextNavSeq != _lastWorkspaceNavigationSeq ||
        nextBusy != _isInteractionBusy ||
        nextAdvanced != _isAdvancedMode) {
      if (nextNavSeq != _lastWorkspaceNavigationSeq) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      setState(() {
        _isInitialized = nextInit;
        _isInteractionBusy = nextBusy;
        _isAdvancedMode = nextAdvanced;
        if (nextNavSeq != _lastWorkspaceNavigationSeq) {
          _lastWorkspaceNavigationSeq = nextNavSeq;
          _isWorkspaceFocusMode = false;
          _selectedTab = 0;
        }
      });
    }
  }

  void _registerSettingsBackGuard(SettingsBackGuard? guard) {
    _settingsBackGuard = guard;
  }

  void _handleSettingsDirtyChanged(bool isDirty) {
    if (!mounted || isDirty == _isSettingsDirty) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      setState(() => _isSettingsDirty = isDirty);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || isDirty == _isSettingsDirty) return;
        setState(() => _isSettingsDirty = isDirty);
      });
    }
  }

  void _registerExitWorkspaceFocusMode(VoidCallback? callback) {
    _exitWorkspaceFocusCallback = callback;
  }

  void _selectTab(int index) {
    if (index == _selectedTab && (index != 0 || !_isWorkspaceFocusMode)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (index != 0) _isWorkspaceFocusMode = false;
      _selectedTab = index;
    });
  }

  Widget _buildLibraryBadge(IconData iconData) {
    return ListenableBuilder(
      listenable: widget.controller.library,
      builder: (context, _) {
        final ctrl = widget.controller;
        final count = ctrl.sessions.length;
        final hasActiveFilter =
            ctrl.librarySearchQuery.trim().isNotEmpty ||
            ctrl.libraryModeFilter != null ||
            ctrl.libraryStatusFilter != null ||
            ctrl.libraryFavoritesOnly;
        final hasMore = ctrl.hasMoreLibrarySessions;
        final scheme = Theme.of(context).colorScheme;
        final badge = Badge(
          isLabelVisible: count > 0,
          backgroundColor: hasActiveFilter ? scheme.secondary : null,
          textColor: hasActiveFilter ? scheme.onSecondary : null,
          label: Text(hasMore ? '$count+' : '$count'),
          child: Icon(iconData),
        );
        if (!hasActiveFilter && !hasMore) return badge;
        return Tooltip(
          message: hasActiveFilter
              ? (hasMore
                    ? 'フィルタ一致（読込済み $count件以上）'
                    : 'フィルタ一致（$count件）')
              : '読込済み $count件以上',
          child: badge,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final width = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.paddingOf(context);
    final isWide = width >= WorkspaceScreen.desktopRailBreakpoint;
    final isCompactWorkspace = !isWide && _selectedTab == 0;
    final isFocusEligible = width < WorkspaceScreen.compactWidthBreakpoint;
    if (!isFocusEligible && _isWorkspaceFocusMode && !_pendingFocusResetScheduled) {
      _pendingFocusResetScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingFocusResetScheduled = false;
        if (!mounted || !_isWorkspaceFocusMode) return;
        final currentWidth = MediaQuery.sizeOf(context).width;
        if (currentWidth < WorkspaceScreen.compactWidthBreakpoint) return;
        setState(() => _isWorkspaceFocusMode = false);
      });
    }
    final isInWorkspaceFocus =
        _selectedTab == 0 && isFocusEligible && _isWorkspaceFocusMode;
    final hideBottomNav = isCompactWorkspace && isInWorkspaceFocus;
    final pages = [
      WorkspaceScreen(
        controller: widget.controller,
        isActive: _selectedTab == 0,
        onOpenSettings: () => _selectTab(2),
        isFocusMode: isFocusEligible && _isWorkspaceFocusMode,
        onToggleFocusMode: () =>
            setState(() => _isWorkspaceFocusMode = !_isWorkspaceFocusMode),
        onRegisterExitFocusMode: _registerExitWorkspaceFocusMode,
        pickDirectoryOverride: widget.pickDirectoryOverride,
        safWriterOverride: widget.safWriterOverride,
      ),
      LibraryScreen(
        controller: widget.controller,
        pickDirectoryOverride: widget.pickDirectoryOverride,
        safWriterOverride: widget.safWriterOverride,
      ),
      SettingsScreen(
        controller: widget.controller,
        isActive: _selectedTab == 2,
        onRegisterBackGuard: _registerSettingsBackGuard,
        onDirtyChanged: _handleSettingsDirtyChanged,
      ),
    ];

    final destinations = [
      const NavigationDestination(
        icon: Icon(Icons.grid_view_outlined),
        selectedIcon: Icon(Icons.grid_view),
        label: 'ワークスペース',
      ),
      NavigationDestination(
        icon: _buildLibraryBadge(Icons.photo_library_outlined),
        selectedIcon: _buildLibraryBadge(Icons.photo_library),
        label: '画像ライブラリ',
      ),
      const NavigationDestination(
        icon: Icon(Icons.settings_outlined),
        selectedIcon: Icon(Icons.settings),
        label: '設定',
      ),
    ];

    final mainContent = Row(
      children: [
        if (isWide)
          NavigationRail(
            selectedIndex: _selectedTab,
            onDestinationSelected: _selectTab,
            labelType: NavigationRailLabelType.all,
            destinations: [
              const NavigationRailDestination(
                icon: Icon(Icons.grid_view_outlined),
                selectedIcon: Icon(Icons.grid_view),
                label: Text('ワークスペース'),
              ),
              NavigationRailDestination(
                icon: _buildLibraryBadge(Icons.photo_library_outlined),
                selectedIcon: _buildLibraryBadge(Icons.photo_library),
                label: const Text('画像ライブラリ'),
              ),
              const NavigationRailDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: Text('設定'),
              ),
            ],
          ),
        if (isWide) const VerticalDivider(width: 1),
        Expanded(
          key: const ValueKey('home_main_content'),
          child: IndexedStack(
            index: _selectedTab,
            children: [
              for (var i = 0; i < pages.length; i++)
                ExcludeFocus(excluding: i != _selectedTab, child: pages[i]),
            ],
          ),
        ),
      ],
    );

    final bottomNavigationBar = (isWide || hideBottomNav)
        ? null
        : NavigationBar(
            selectedIndex: _selectedTab,
            onDestinationSelected: _selectTab,
            destinations: destinations,
          );

    final onSettingsTab = _selectedTab == 2;
    final scheme = Theme.of(context).colorScheme;
    final shouldBlockPop =
        isInWorkspaceFocus ||
        (onSettingsTab && _isSettingsDirty) ||
        _isInteractionBusy;
    return PopScope(
      canPop: !shouldBlockPop,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (isInWorkspaceFocus) {
          if (_exitWorkspaceFocusCallback != null) {
            _exitWorkspaceFocusCallback!();
          } else if (_isWorkspaceFocusMode) {
            setState(() => _isWorkspaceFocusMode = false);
          }
          return;
        }
        if (_isConfirmingExit) return;
        final needsSettingsDiscard =
            _selectedTab == 2 && (_settingsBackGuard?.isDirty() ?? false);
        final needsBusyConfirm = widget.controller.isInteractionBusy;
        if (!needsSettingsDiscard && !needsBusyConfirm) {
          return;
        }
        _isConfirmingExit = true;
        final seq = ++_exitConfirmSeq;
        final dialogCtrl = widget.controller;
        try {
          if (needsSettingsDiscard) {
            final discarded = await _settingsBackGuard!.confirmDiscard();
            if (!discarded ||
                !mounted ||
                !identical(widget.controller, dialogCtrl)) {
              return;
            }
          }
          if (widget.controller.isInteractionBusy) {
            if (!context.mounted) return;
            final leave = await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('生成・送信処理が実行中です'),
                content: const Text(
                  '現在、画像生成または一斉送信が進行中です。アプリを終了すると進行中の処理が中断され、有料 API の課金が途中で発生する可能性があります。終了しますか？',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('キャンセル'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('終了する'),
                  ),
                ],
              ),
            );
            if (leave != true ||
                !mounted ||
                !identical(widget.controller, dialogCtrl)) {
              return;
            }
          }
          if (needsSettingsDiscard) {
            _settingsBackGuard?.resetDraft();
          }
          if (!context.mounted) return;
          final nav = Navigator.of(context);
          if (nav.canPop()) {
            nav.pop();
          } else {
            await SystemNavigator.pop();
          }
        } finally {
          if (seq == _exitConfirmSeq) {
            _isConfirmingExit = false;
          }
        }
      },
      child: Scaffold(
      appBar: isCompactWorkspace
          ? null
          : AppBar(
              title: const Text(
                'AI Studio Multiple Creator',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              centerTitle: false,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Divider(
                  height: 1,
                  color: scheme.outlineVariant,
                ),
              ),
              actions: [
                if (_isAdvancedMode)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: ActionChip(
                      avatar: Icon(
                        Icons.tune,
                        size: 14,
                        color: onSettingsTab
                            ? scheme.onSurfaceVariant
                            : scheme.primary,
                      ),
                      label: Text(
                        'アドバンス',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(
                              color: onSettingsTab
                                  ? scheme.onSurfaceVariant
                                  : scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(
                        color: (onSettingsTab
                                ? scheme.outlineVariant
                                : scheme.primary)
                            .withValues(alpha: 0.4),
                      ),
                      backgroundColor: (onSettingsTab
                              ? scheme.surfaceContainerHighest
                              : scheme.primaryContainer)
                          .withValues(alpha: 0.45),
                      tooltip: onSettingsTab
                          ? 'アドバンスモード有効（設定タブ表示中）'
                          : '設定でアドバンスモードを変更',
                      onPressed: onSettingsTab ? null : () => _selectTab(2),
                    ),
                  ),
              ],
            ),
      body: Stack(
        children: [
          SafeArea(
            top: isCompactWorkspace,
            bottom: bottomNavigationBar == null,
            left: true,
            right: true,
            child: mainContent,
          ),
          Positioned(
            top: isCompactWorkspace ? viewPadding.top + 8 : 10,
            left: viewPadding.left + 12,
            right: viewPadding.right + 12,
            child: Align(
              alignment: Alignment.topRight,
              heightFactor: 1.0,
              child: CaptureNotificationOverlay(
                controller: widget.controller,
                applyHorizontalSafeArea: false,
                autoDismissDuration: widget.captureNotificationDuration,
                pickDirectoryOverride: widget.pickDirectoryOverride,
                safWriterOverride: widget.safWriterOverride,
                routeObserver: widget.captureRouteObserver,
                onInspectSession: (sessionId) {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => SynchronizedCompareView(
                        sessionId: sessionId,
                        controller: widget.controller,
                        pickDirectoryOverride: widget.pickDirectoryOverride,
                        safWriterOverride: widget.safWriterOverride,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: bottomNavigationBar,
      ),
    );
  }
}
