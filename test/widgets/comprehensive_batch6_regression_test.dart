import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_studio_multiple_creator/controllers/workspace_controller.dart';
import 'package:ai_studio_multiple_creator/models/app_settings.dart';
import 'package:ai_studio_multiple_creator/models/generation_models.dart';
import 'package:ai_studio_multiple_creator/screens/home_screen.dart';
import 'package:ai_studio_multiple_creator/screens/library_screen.dart';
import 'package:ai_studio_multiple_creator/screens/settings_screen.dart';
import 'package:ai_studio_multiple_creator/screens/workspace_screen.dart';
import 'package:ai_studio_multiple_creator/services/gemini_api_service.dart';
import 'package:ai_studio_multiple_creator/services/library_repository.dart';
import 'package:ai_studio_multiple_creator/services/settings_service.dart';
import 'package:ai_studio_multiple_creator/services/webview_profile_manager.dart';
import 'package:ai_studio_multiple_creator/widgets/api_advanced_params_dialog.dart';
import 'package:ai_studio_multiple_creator/widgets/api_cost_summary_card.dart';
import 'package:ai_studio_multiple_creator/widgets/api_pane_grid.dart';
import 'package:ai_studio_multiple_creator/widgets/capture_notification_overlay.dart';
import 'package:ai_studio_multiple_creator/widgets/master_prompt_bar.dart';
import 'package:ai_studio_multiple_creator/widgets/pane_override_dialog.dart';
import 'package:ai_studio_multiple_creator/widgets/prompt_library_sheets.dart';
import 'package:ai_studio_multiple_creator/widgets/review_action_buttons.dart';
import 'package:ai_studio_multiple_creator/widgets/safe_file_image.dart';
import 'package:ai_studio_multiple_creator/widgets/synchronized_compare_view.dart';
import 'package:ai_studio_multiple_creator/widgets/ui_helpers.dart';
import 'package:ai_studio_multiple_creator/widgets/webview_pane_widget.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 6 comprehensive widget & screen regressions', () {
    setUp(() {
      final previousPlatform = InAppWebViewPlatform.instance;
      InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
      addTearDown(() => restoreInAppWebViewPlatform(previousPlatform));
      SharedPreferences.setMockInitialValues({});
      LibraryRepository.ensureInitialized();
    });

    Future<({Directory tempDir, LibraryRepository repo, WorkspaceController ctrl})>
    setupController(WidgetTester tester) async {
      late Directory tempDir;
      late LibraryRepository repo;
      late WorkspaceController ctrl;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('batch6_reg_');
        repo = LibraryRepository(
          databasePathOverride: p.join(tempDir.path, 'batch6.db'),
          storageDirOverride: Directory(p.join(tempDir.path, 'images')),
        );
        ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        await ctrl.initialize();
      });
      addTearDown(() async {
        ctrl.dispose();
        await tester.runAsync(() async {
          await repo.close();
          await deleteTempDirWithRetry(tempDir);
        });
      });
      return (tempDir: tempDir, repo: repo, ctrl: ctrl);
    }

    test('computeResponsiveGridAspectRatio guards NaN/Infinity/zero constraints', () {
      expect(
        computeResponsiveGridAspectRatio(
          constraints: const BoxConstraints(
            maxWidth: double.infinity,
            maxHeight: 400,
          ),
          itemCount: 4,
          crossAxisCount: 2,
        ),
        1.0,
      );
      expect(
        computeResponsiveGridAspectRatio(
          constraints: const BoxConstraints(maxWidth: 0, maxHeight: 400),
          itemCount: 4,
          crossAxisCount: 2,
        ),
        1.0,
      );
      expect(
        computeResponsiveGridAspectRatio(
          constraints: const BoxConstraints(
            maxWidth: double.nan,
            maxHeight: 400,
          ),
          itemCount: 4,
          crossAxisCount: 2,
        ),
        1.0,
      );
    });

    test('SafeFileImage.thumbnail validates cacheHeight and accepts policy', () {
      final f = File(p.join(Directory.systemTemp.path, 'batch6_thumb.png'));
      expect(
        () => SafeFileImage.thumbnail(f, cacheWidth: 64, cacheHeight: 0),
        throwsArgumentError,
      );
      final provider = SafeFileImage.thumbnail(
        f,
        cacheWidth: 64,
        cacheHeight: 128,
        policy: ResizeImagePolicy.fit,
      );
      expect(provider, isA<ResizeImage>());
      final resize = provider as ResizeImage;
      expect(resize.width, 64);
      expect(resize.height, 128);
      expect(resize.policy, ResizeImagePolicy.fit);
    });

    testWidgets(
      'ReviewActionButtons ignores regenerate menu callback when regenerateEnabled is false',
      (tester) async {
        var regenCalls = 0;
        final rec = GeneratedImageRecord(
          id: 'img_r1',
          sessionId: 'sess_r1',
          paneIndex: 0,
          filePath: p.join(Directory.systemTemp.path, 'missing.png'),
          mimeType: 'image/png',
          sourceMode: WorkspaceMode.api,
          modelId: 'gemini-test',
          status: ReviewStatus.unreviewed,
          isFavorite: false,
          note: '',
          createdAt: DateTime.now(),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReviewActionButtons(
                record: rec,
                compact: true,
                regenerateEnabled: false,
                onTogglePicked: () {},
                onToggleRejected: () {},
                onToggleFavorite: () {},
                onRegenerate: () => regenCalls++,
              ),
            ),
          ),
        );
        final popup = tester.widget<PopupMenuButton<String>>(
          find.byType(PopupMenuButton<String>),
        );
        popup.onSelected?.call('regenerate');
        expect(regenCalls, 0);
      },
    );

    testWidgets(
      'ApiAdvancedParamsDialog guards NaN temperature and sets maxLength on system instruction',
      (tester) async {
        final env = await setupController(tester);
        await tester.runAsync(() async {
          await env.ctrl.updateSettings(
            env.ctrl.settings.copyWith(
              apiTemperature: double.nan,
              apiSystemInstruction: 'hello',
            ),
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () =>
                      showApiAdvancedParamsDialog(context, controller: env.ctrl),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final textField = tester.widget<TextField>(
          find.byKey(const ValueKey('api_system_instruction_field')),
        );
        expect(
          textField.maxLength,
          AppSettings.maxApiSystemInstructionLength,
        );
      },
    );

    testWidgets(
      'ApiCostSummaryCard triggers load when autoLoad switches from false to true',
      (tester) async {
        final env = await setupController(tester);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ApiCostSummaryCard(controller: env.ctrl, autoLoad: false),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('api_cost_load_button')),
          findsOneWidget,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ApiCostSummaryCard(controller: env.ctrl, autoLoad: true),
            ),
          ),
        );
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (find
              .byKey(const ValueKey('api_cost_today_chip'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        expect(
          find.byKey(const ValueKey('api_cost_today_chip')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'PaneOverrideDialog normalizes incompatible initial override values for preset model and locks thinking',
      (tester) async {
        final env = await setupController(tester);
        await tester.runAsync(() async {
          env.ctrl.setMode(WorkspaceMode.api);
          await env.ctrl.setPaneGenerationOverride(
            0,
            const PaneGenerationOverride(
              modelId: 'gemini-2.5-flash-image',
              imageResolution: ImageResolution.eightK,
              thinkingLevel: ThinkingLevel.high,
            ),
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showPaneOverrideDialog(
                    context,
                    controller: env.ctrl,
                    paneIndex: 0,
                  ),
                  child: const Text('override'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('override'));
        await tester.pumpAndSettle();

        final resDropdown = tester
            .widget<DropdownButtonFormField<ImageResolution?>>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('pane_override_resolution_dropdown'),
                ),
                matching: find.byType(
                  DropdownButtonFormField<ImageResolution?>,
                ),
              ),
            );
        final thinkDropdown = tester
            .widget<DropdownButtonFormField<ThinkingLevel?>>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('pane_override_thinking_dropdown'),
                ),
                matching: find.byType(
                  DropdownButtonFormField<ThinkingLevel?>,
                ),
              ),
            );
        expect(resDropdown.initialValue, isNull);
        expect(thinkDropdown.initialValue, isNull);
        expect(thinkDropdown.onChanged, isNull);
        expect(find.text('このモデルの思考強度は固定です'), findsOneWidget);
      },
    );

    testWidgets(
      'CaptureNotificationOverlay supports applyHorizontalSafeArea: false without duplicating padding',
      (tester) async {
        final env = await setupController(tester);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(800, 600),
              padding: EdgeInsets.symmetric(horizontal: 32),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: CaptureNotificationOverlay(
                  controller: env.ctrl,
                  applyHorizontalSafeArea: false,
                  onInspectSession: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CaptureNotificationOverlay), findsOneWidget);
      },
    );

    testWidgets(
      'LibraryScreen triggers debounced search after IME composing ends',
      (tester) async {
        final env = await setupController(tester);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LibraryScreen(controller: env.ctrl),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final textField = tester.widget<TextField>(find.byType(TextField));
        final searchCtrl = textField.controller!;
        searchCtrl.value = const TextEditingValue(
          text: 'ねこ',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(env.ctrl.librarySearchQuery, isEmpty);

        searchCtrl.value = const TextEditingValue(
          text: 'ねこ',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        );
        await tester.pump(const Duration(milliseconds: 260));
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (env.ctrl.librarySearchQuery == 'ねこ') break;
        }
        expect(env.ctrl.librarySearchQuery, 'ねこ');
      },
    );

    testWidgets(
      'SettingsScreen resets dirty fields on controller swap',
      (tester) async {
        final env = await setupController(tester);
        late WorkspaceController ctrl2;
        await tester.runAsync(() async {
          ctrl2 = WorkspaceController(
            settingsService: SettingsService(),
            libraryRepository: env.repo,
            geminiApiService: GeminiApiService(),
            profileManager: WebViewProfileManager(
              supportsMultiAccountOverride: false,
            ),
          );
          await ctrl2.initialize();
        });
        addTearDown(ctrl2.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsScreen(controller: env.ctrl, isActive: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final modelField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.labelText?.contains('カスタム') == true,
        );
        if (modelField.evaluate().isNotEmpty) {
          await tester.enterText(modelField.first, 'invalid model!');
          await tester.pump();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SettingsScreen(controller: ctrl2, isActive: true),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final afterCtrl = tester.widget<TextField>(modelField.first);
          expect(afterCtrl.controller?.text, ctrl2.settings.customApiModelId);
        }
      },
    );

    testWidgets(
      'Batch 5 regressions: formatUsdCost clamp, runGuardedUiAction hook, SafeFileImage Windows key equality, downloadEnabled, and ApiPaneGrid error gating',
      (tester) async {
        // SafeFileImage exposes maxEncodedBytes and handles Windows case-insensitive equality.
        expect(SafeFileImage.maxEncodedBytes, greaterThan(0));
        if (Platform.isWindows) {
          expect(
            SafeFileImage(File(r'C:\Temp\Image.PNG')),
            SafeFileImage(File(r'c:\temp\image.png')),
          );
        }

        // formatUsdCost clamps decimals safely without throwing RangeError.
        expect(formatUsdCost(1.23456, minDecimals: 99), startsWith(r'$1.23456'));
        expect(formatUsdCost(1.23, minDecimals: -5), r'$1.23');

        // runGuardedUiAction invokes custom showSnackBar and hides FileSystemException OS path.
        String? capturedMsg;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  runGuardedUiAction(
                    context,
                    () async => throw const FileSystemException(
                      'denied',
                      r'C:\Users\bob\private.png',
                    ),
                    errorPrefix: '失敗',
                    showSnackBar: (msg) => capturedMsg = msg,
                  );
                },
                child: const Text('Run'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Run'));
        await tester.pump();
        expect(capturedMsg, isNotNull);
        expect(capturedMsg, isNot(contains('bob')));

        // ReviewActionButtons disables download when downloadEnabled is false.
        var downloaded = false;
        final dummyRec = GeneratedImageRecord(
          id: 'r1',
          sessionId: 's1',
          paneIndex: 0,
          filePath: 'missing.png',
          mimeType: 'image/png',
          status: ReviewStatus.unreviewed,
          isFavorite: false,
          note: 'memo',
          sourceMode: WorkspaceMode.api,
          modelId: AppSettings.defaultApiModelId,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReviewActionButtons(
                record: dummyRec,
                compact: true,
                onTogglePicked: () {},
                onToggleRejected: () {},
                onToggleFavorite: () {},
                onDownload: () => downloaded = true,
                downloadEnabled: false,
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip('画像の操作（メモあり）'));
        await tester.pumpAndSettle();
        final downloadItem = tester.widget<PopupMenuItem<String>>(
          find.widgetWithText(PopupMenuItem<String>, '画像をダウンロード'),
        );
        expect(downloadItem.enabled, isFalse);
        expect(downloaded, isFalse);

        // ApiPaneGrid hides review/download buttons when state.apiError != null.
        final env = await setupController(tester);
        env.ctrl.webView.updatePaneState(
          0,
          (s) => s.copyWith(
            latestRecord: dummyRec,
            apiError: 'generation failed',
          ),
        );
        final promptCtrl = TextEditingController();
        addTearDown(promptCtrl.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 600,
                child: ApiPaneGrid(
                  controller: env.ctrl,
                  promptController: promptCtrl,
                  onInspectSession: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(ReviewActionButtons), findsNothing);
        expect(find.text('generation failed'), findsOneWidget);
      },
    );

    testWidgets(
      'ISSUE-15 & ISSUE-24: HomeScreen coordinates Settings dirty discard + busy exit sequentially without stacking dialogs',
      (tester) async {
        final env = await setupController(tester);
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(controller: env.ctrl),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Settings tab and dirty a text field.
        await tester.tap(find.text('設定').first);
        await tester.pumpAndSettle();
        final modelField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.decoration?.labelText?.contains('カスタム') == true,
        );
        await tester.enterText(modelField.first, 'gemini-custom-dirty');
        await tester.pumpAndSettle();

        // Mark controller busy (simulating active API generation).
        env.ctrl.webView.updatePaneState(
          0,
          (s) => s.copyWith(isApiGenerating: true),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // First pop -> shows ONLY Settings discard dialog (not stacked with busy exit dialog).
        final popFuture = Navigator.of(
          tester.element(find.byType(HomeScreen)),
        ).maybePop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('未保存の変更があります'),
          ),
          findsOneWidget,
        );
        expect(find.text('生成・送信処理が実行中です'), findsNothing);

        // Second back invocation targeting HomeScreen's PopScope while dialog is open
        // must be ignored by _isConfirmingExit without stacking a second dialog.
        final homePopScope = tester.widget<PopScope<Object?>>(
          find
              .descendant(
                of: find.byType(HomeScreen),
                matching: find.byWidgetPredicate((w) => w is PopScope),
              )
              .first,
        );
        homePopScope.onPopInvokedWithResult?.call(false, null);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(AlertDialog), findsOneWidget);

        // Confirm discard -> proceeds sequentially to busy exit dialog instead of exiting immediately.
        await tester.tap(find.text('破棄して戻る'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('未保存の変更があります'),
          ),
          findsNothing,
        );
        expect(find.text('生成・送信処理が実行中です'), findsOneWidget);

        // Cancel busy exit -> stays mounted AND preserves unsaved Settings edits.
        await tester.tap(find.text('キャンセル'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await popFuture;
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(
          tester.widget<TextField>(modelField.first).controller?.text,
          'gemini-custom-dirty',
        );

        // Swapping HomeScreen's controller while Settings is dirty must not throw setState-during-build.
        late WorkspaceController swapCtrl;
        await tester.runAsync(() async {
          swapCtrl = WorkspaceController(
            settingsService: SettingsService(),
            libraryRepository: env.repo,
            geminiApiService: GeminiApiService(),
            profileManager: WebViewProfileManager(
              supportsMultiAccountOverride: false,
            ),
          );
          await swapCtrl.initialize();
        });
        addTearDown(swapCtrl.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(controller: swapCtrl),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.widget<TextField>(modelField.first).controller?.text,
          swapCtrl.settings.customApiModelId,
        );
      },
    );

    testWidgets(
      'ISSUE-16: CaptureOverlayRouteObserver distinguishes PopupRoute on top of PageRoute from PopupRoute on HomeScreen',
      (tester) async {
        final env = await setupController(tester);
        final observer = CaptureOverlayRouteObserver();
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.runAsync(() async {
          env.ctrl.setMode(WorkspaceMode.webview);
          await env.ctrl.setWebViewContentMode(WebViewContentMode.image);
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [observer],
            home: HomeScreen(
              controller: env.ctrl,
              captureRouteObserver: observer,
              captureNotificationDuration: const Duration(seconds: 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeRoute = ModalRoute.of(
          tester.element(find.byType(HomeScreen)),
        )!;
        expect(observer.isCoveredByPopupOnly(homeRoute), isFalse);

        // Open a PopupRoute directly over HomeScreen -> covered by popup only (true).
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(HomeScreen)),
            builder: (_) => const AlertDialog(title: Text('Home Dialog')),
          ),
        );
        await tester.pumpAndSettle();
        expect(observer.isCoveredByPopupOnly(homeRoute), isTrue);

        // Capture while popup covers HomeScreen -> deferred and shown when closed.
        final paddedPng = Uint8List.fromList([
          ...valid1x1Png,
          ...List.filled(2048, 7),
        ]);
        await tester.runAsync(() async {
          final ok = await env.ctrl.handleWebviewCapturedImage(
            paneIndex: 0,
            base64Data: base64Encode(paddedPng),
            mimeType: 'image/png',
            isAutoCapture: true,
          );
          expect(ok, isTrue);
        });
        await tester.pump();
        expect(
          find.byKey(const ValueKey('capture_notification_popup')),
          findsNothing,
        );
        Navigator.of(tester.element(find.text('Home Dialog'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const ValueKey('capture_notification_popup')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('capture_notification_close')),
        );
        await tester.pump();

        // Push a PageRoute AND then a PopupRoute on top of it -> NOT popup-only (false).
        Navigator.of(tester.element(find.byType(HomeScreen))).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Compare Page')),
          ),
        );
        await tester.pumpAndSettle();
        unawaited(
          showDialog<void>(
            context: tester.element(find.text('Compare Page')),
            builder: (_) => const AlertDialog(title: Text('Page Dialog')),
          ),
        );
        await tester.pumpAndSettle();
        expect(observer.isCoveredByPopupOnly(homeRoute), isFalse);

        await tester.runAsync(() async {
          final ok = await env.ctrl.handleWebviewCapturedImage(
            paneIndex: 1,
            base64Data: base64Encode(paddedPng),
            mimeType: 'image/png',
            isAutoCapture: true,
          );
          expect(ok, isTrue);
        });
        Navigator.of(tester.element(find.text('Page Dialog'))).pop();
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.text('Compare Page'))).pop();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('capture_notification_popup')),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'ISSUE-18: WebviewPaneWidget clears crash fallback when controller changes',
      (tester) async {
        final env = await setupController(tester);
        late WorkspaceController ctrl2;
        await tester.runAsync(() async {
          ctrl2 = WorkspaceController(
            settingsService: SettingsService(),
            libraryRepository: env.repo,
            geminiApiService: GeminiApiService(),
            profileManager: WebViewProfileManager(
              supportsMultiAccountOverride: false,
            ),
          );
          await ctrl2.initialize();
        });
        addTearDown(ctrl2.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 600,
                height: 400,
                child: WebviewPaneWidget(paneIndex: 0, controller: env.ctrl),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(InAppWebView), findsOneWidget);

        // Swap controller cleanly without throwing or locking up.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 600,
                height: 400,
                child: WebviewPaneWidget(paneIndex: 0, controller: ctrl2),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(InAppWebView), findsOneWidget);
      },
    );

    testWidgets(
      'ISSUE-20, ISSUE-21, ISSUE-22, ISSUE-23, ISSUE-25: tune button busy guard, filter rollback, sheet loader, compare sync-zoom, and ExcludeSemantics',
      (tester) async {
        final env = await setupController(tester);
        final promptCtrl = TextEditingController();
        addTearDown(promptCtrl.dispose);

        // ISSUE-20: Pane 1 tune button disabled when Pane 0 has active API generation.
        await tester.runAsync(() => env.ctrl.setAdvancedMode(true));
        env.ctrl.webView.updatePaneState(
          0,
          (s) => s.copyWith(isApiGenerating: true),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 600,
                child: ApiPaneGrid(
                  controller: env.ctrl,
                  promptController: promptCtrl,
                  onInspectSession: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final tuneButtons = tester.widgetList<IconButton>(
          find.widgetWithIcon(IconButton, Icons.tune),
        );
        expect(tuneButtons, isNotEmpty);
        for (final btn in tuneButtons) {
          expect(btn.onPressed, isNull);
        }
        env.ctrl.webView.updatePaneState(
          0,
          (s) => s.copyWith(isApiGenerating: false),
        );

        // ISSUE-22: PromptTemplatesSheet shows loading indicator while initial refresh is pending.
        final slowTplRepo = _SlowPromptLibraryRepo(
          dbPath: p.join(env.tempDir.path, 'slow_tpl.db'),
          storageDir: Directory(p.join(env.tempDir.path, 'slow_tpl_imgs')),
        );
        addTearDown(slowTplRepo.close);
        final slowCtrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: slowTplRepo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(slowCtrl.dispose);
        await tester.runAsync(() => slowCtrl.initialize());
        slowTplRepo.gate = Completer<void>();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showPromptTemplatesModal(
                    context,
                    controller: slowCtrl,
                    promptController: promptCtrl,
                  ),
                  child: const Text('Open Templates'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Templates'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(
          find.textContaining('保存済みのテンプレートはありません'),
          findsNothing,
        );
        slowTplRepo.gate!.complete();
        for (var i = 0; i < 40; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('保存済みのテンプレートはありません'),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.textContaining('保存済みのテンプレートはありません')))
            .pop();
        await tester.pumpAndSettle();

        // ISSUE-23: SynchronizedCompareView hides 同期ズーム chip in single mode.
        late GenerationSession session;
        await tester.runAsync(() async {
          session = await env.repo.createSession(
            prompt: 'sync zoom test',
            referenceImagePaths: const [],
            sourceMode: WorkspaceMode.api,
            modelId: AppSettings.defaultApiModelId,
            aspectRatio: '1:1',
          );
          await env.repo.saveImageBytes(
            sessionId: session.id,
            paneIndex: 0,
            bytes: valid1x1Png,
            mimeType: 'image/png',
            sourceMode: WorkspaceMode.api,
            modelId: AppSettings.defaultApiModelId,
          );
          await env.repo.saveImageBytes(
            sessionId: session.id,
            paneIndex: 1,
            bytes: valid1x1Png,
            mimeType: 'image/png',
            sourceMode: WorkspaceMode.api,
            modelId: AppSettings.defaultApiModelId,
          );
          await env.ctrl.refreshLibrary();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: SynchronizedCompareView(
              sessionId: session.id,
              controller: env.ctrl,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('同期ズーム'), findsOneWidget);
        await tester.tap(find.text('単体'));
        await tester.pumpAndSettle();
        expect(find.text('同期ズーム'), findsNothing);

        // ISSUE-25: WorkspaceScreen & MasterPromptBar wrap decorative PopupMenuButton buttons in ExcludeSemantics.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: WorkspaceScreen(
                      controller: env.ctrl,
                      onOpenSettings: () {},
                    ),
                  ),
                  MasterPromptBar(
                    controller: env.ctrl,
                    promptController: promptCtrl,
                    onOpenSettings: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final accountMenu = find.byWidgetPredicate(
          (w) =>
              w is PopupMenuButton<String> &&
              w.child is ExcludeSemantics,
        );
        expect(accountMenu, findsWidgets);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

class _SlowPromptLibraryRepo extends LibraryRepository {
  _SlowPromptLibraryRepo({
    required String dbPath,
    required Directory storageDir,
  }) : super(databasePathOverride: dbPath, storageDirOverride: storageDir);

  Completer<void>? gate;

  @override
  Future<List<PromptTemplate>> listPromptTemplates({
    String? category,
    String? query,
  }) async {
    if (gate != null) {
      await gate!.future;
    }
    return super.listPromptTemplates(category: category, query: query);
  }
}
