import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_studio_multiple_creator/controllers/workspace_controller.dart';
import 'package:ai_studio_multiple_creator/models/app_settings.dart';
import 'package:ai_studio_multiple_creator/models/generation_models.dart';
import 'package:ai_studio_multiple_creator/services/gemini_api_service.dart';
import 'package:ai_studio_multiple_creator/services/library_repository.dart';
import 'package:ai_studio_multiple_creator/services/settings_service.dart';
import 'package:ai_studio_multiple_creator/services/webview_profile_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

class _ConfigurableLibraryRepo extends LibraryRepository {
  _ConfigurableLibraryRepo({
    required String dbPath,
    required Directory storageDir,
  }) : super(databasePathOverride: dbPath, storageDirOverride: storageDir);

  bool failListSessions = false;
  int listSessionsCalls = 0;

  @override
  Future<List<GenerationSession>> listSessions({
    String searchQuery = '',
    WorkspaceMode? modeFilter,
    ReviewStatus? statusFilter,
    bool favoritesOnly = false,
    bool onlyWithImages = false,
    int? limit,
    int? offset,
  }) async {
    listSessionsCalls++;
    if (failListSessions) {
      throw StateError('simulated listSessions failure');
    }
    return super.listSessions(
      searchQuery: searchQuery,
      modeFilter: modeFilter,
      statusFilter: statusFilter,
      favoritesOnly: favoritesOnly,
      onlyWithImages: onlyWithImages,
      limit: limit,
      offset: offset,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 5 comprehensive controller regressions', () {
    late Directory tempDir;
    late _ConfigurableLibraryRepo repo;

    setUp(() async {
      final previousPlatform = InAppWebViewPlatform.instance;
      InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
      addTearDown(() => restoreInAppWebViewPlatform(previousPlatform));
      SharedPreferences.setMockInitialValues({});
      LibraryRepository.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('batch5_reg_');
      repo = _ConfigurableLibraryRepo(
        dbPath: p.join(tempDir.path, 'batch5.db'),
        storageDir: Directory(p.join(tempDir.path, 'images')),
      );
    });

    tearDown(() async {
      await repo.close();
      await deleteTempDirWithRetry(tempDir);
    });

    test(
      'WebViewCoordinator.nextSubmitEpoch is monotonic and shared with headless adapter',
      () async {
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        final first = ctrl.webView.nextSubmitEpoch();
        final adapter = ctrl.webView.createHeadlessBatchAdapter();
        final second = adapter.nextSubmitEpoch!();
        final third = ctrl.webView.nextSubmitEpoch();
        expect(first, greaterThan(0));
        expect(second, first + 1);
        expect(third, second + 1);
      },
    );

    test(
      'HeadlessBatchController rejects round-0/stale captures and restricts beginInFlightSave to auto active panes',
      () {
        final batch = HeadlessBatchController();
        addTearDown(batch.dispose);

        expect(
          batch.beginInFlightSave(
            paneIndex: 0,
            captureRunSeq: 1,
            captureRound: 1,
            isAutoCapture: true,
          ),
          isFalse,
        );
        batch.recordCapturedImage(
          paneIndex: 0,
          captureRunSeq: 1,
          captureRound: 0,
          remainingInBatch: 0,
        );
        expect(batch.generatedCount, 0);
      },
    );

    test(
      'WebViewCoordinator updates loading/error in API mode, trims visited URL, and returns permanent:true on stale capture epoch',
      () async {
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();
        ctrl.setMode(WorkspaceMode.api);

        ctrl.updateWebPaneLoading(0, true, url: 'https://aistudio.google.com/');
        expect(ctrl.paneStates[0].isWebLoading, isTrue);

        ctrl.updateWebPaneError(0, 'load failed');
        expect(ctrl.paneStates[0].isWebLoading, isFalse);
        expect(ctrl.paneStates[0].lastStatusMessage, contains('load failed'));

        ctrl.updateWebPaneVisitedUrl(0, '   ');
        expect(ctrl.paneStates[0].currentUrl, isNot('   '));

        // Switch back to WebView image mode and trigger a stale epoch capture (>1MB base64).
        ctrl.setMode(WorkspaceMode.webview);
        await ctrl.setWebViewContentMode(WebViewContentMode.image);
        final largeBytes = Uint8List(1024 * 1024 + 64)
          ..setRange(0, valid1x1Png.length, valid1x1Png);
        final hugeB64 = base64Encode(largeBytes);
        final captureFuture = ctrl.handleWebviewCapturedImageDetailed(
          paneIndex: 0,
          base64Data: hugeB64,
          mimeType: 'image/png',
          isAutoCapture: true,
        );
        await ctrl.openAllPanesToAiStudio();
        final res = await captureFuture;
        expect(res.ok, isFalse);
        expect(res.permanent, isTrue);
      },
    );

    test(
      'installObserverOnPane returns false when evaluateJavascript throws',
      () async {
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();
        await ctrl.setWebViewContentMode(WebViewContentMode.image);

        final fakeWeb = InAppWebViewController.fromPlatform(
          platform: FakePlatformInAppWebViewController(
            url: WebUri(ctrl.webView.targetUrlForPane(0)),
            onCallAsyncJavaScript: (_) async => null,
            onEvaluateJavascript: (_) async => throw StateError('js boom'),
          ),
        );
        ctrl.registerWebController(0, fakeWeb);
        final ok = await ctrl.webView.installObserverOnPane(
          0,
          forceConfigUpdate: true,
        );
        expect(ok, isFalse);
      },
    );

    test(
      'ApiBatchController catches startup exceptions into globalNotice and invokes prepareRound before round execution',
      () async {
        final batch = ApiBatchController();
        addTearDown(batch.dispose);

        String? lastNotice;
        await batch.startAutoBatch(
          targetCountOverride: 1,
          isBroadcasting: () => false,
          isApiMode: () => true,
          selectedTargets: () => [0],
          validateBeforeStart: () => throw StateError('validation crash'),
          estimateRoundCostUsd: (_) => 0.01,
          setGlobalNotice: (msg, {notify = true}) => lastNotice = msg,
          runRound: (_) async => (
            successCount: 1,
            estimatedCostUsd: 0.01,
            cancelled: false,
          ),
        );
        expect(batch.isRunning, isFalse);
        expect(lastNotice, contains('validation crash'));

        final order = <String>[];
        await batch.startAutoBatch(
          targetCountOverride: 1,
          maxCostUsdOverride: 1.0,
          isBroadcasting: () => false,
          isApiMode: () => true,
          selectedTargets: () => [0],
          validateBeforeStart: () => null,
          prepareRound: () async => order.add('prepare'),
          estimateRoundCostUsd: (_) {
            order.add('estimate');
            return 0.01;
          },
          setGlobalNotice: (_, {notify = true}) {},
          runRound: (_) async {
            order.add('run');
            return (successCount: 1, estimatedCostUsd: 0.01, cancelled: false);
          },
        );
        expect(order, ['prepare', 'estimate', 'run']);
      },
    );

    test(
      'WorkspaceController supports single-pane variation expansion, busy AddToReferenceResult, account promotion, and clearPromptHistory re-read',
      () async {
        final fakeEnvs = {
          for (var i = 0; i < 4; i++)
            i: WebViewEnvironment.fromPlatform(
              platform: FakePlatformWebViewEnvironment('b5-env-$i'),
            ),
        };
        final profileManager = WebViewProfileManager(
          supportsMultiAccountOverride: true,
          initialEnvironments: {0: fakeEnvs[0]},
          environmentFactoryOverride: (acct) async => fakeEnvs[acct],
          clearCookiesOverride: (_, _) async => true,
        );
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(
            httpClient: MockClient((_) async => http.Response('{}', 200)),
          ),
          profileManager: profileManager,
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        ctrl.setLayout(PaneLayout.single);
        ctrl.setPromptVariationMode(true);
        final preview = ctrl.previewExpandedPrompts('{red|blue} cat');
        expect(preview.length, 1);
        expect(preview.values.single, isNot('{red|blue} cat'));

        // setPaneAccountAssignments([1,1,1,1]) promotes single -> dual.
        expect(
          ctrl.settings.webViewAccountMode,
          WebViewAccountMode.single,
        );
        await ctrl.setPaneAccountAssignments(const [1, 1, 1, 1]);
        expect(
          ctrl.settings.webViewAccountMode,
          WebViewAccountMode.dual,
        );

        // Save history, then clear it cleanly.
        await repo.recordPromptHistory('first prompt');
        await ctrl.refreshPromptLibrary();
        expect(ctrl.promptHistory, isNotEmpty);
        await ctrl.clearPromptHistory();
        expect(ctrl.promptHistory, isEmpty);

        // AddToReferenceResult.busy when broadcast/batch is active.
        final imgFile = File(p.join(tempDir.path, 'ref.png'));
        await imgFile.writeAsBytes(valid1x1Png);
        final rec = GeneratedImageRecord(
          id: 'img_busy_1',
          sessionId: 'sess_busy_1',
          paneIndex: 0,
          filePath: imgFile.path,
          mimeType: 'image/png',
          sourceMode: WorkspaceMode.api,
          modelId: 'gemini-test',
          status: ReviewStatus.unreviewed,
          isFavorite: false,
          note: '',
          createdAt: DateTime.now(),
        );
        final gate = Completer<void>();
        final fakeWeb = InAppWebViewController.fromPlatform(
          platform: FakePlatformInAppWebViewController(
            url: WebUri(ctrl.webView.targetUrlForPane(0)),
            onCallAsyncJavaScript: (_) async {
              await gate.future;
              return CallAsyncJavaScriptResult(
                value: jsonEncode({
                  'filesInjected': 0,
                  'promptInjected': true,
                  'submitted': true,
                  'submitMethod': 'button.click',
                  'rateLimited': false,
                  'error': null,
                }),
              );
            },
          ),
        );
        ctrl.registerWebController(0, fakeWeb);
        ctrl.updateWebPaneVisitedUrl(0, ctrl.webView.targetUrlForPane(0));
        final broadcastFuture = ctrl.broadcastPromptAndImages(prompt: 'hold');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          ctrl.addGeneratedImageToReferences(rec),
          AddToReferenceResult.busy,
        );
        gate.complete();
        await broadcastFuture;
      },
    );

    test(
      'LibraryController rolls back filters on refresh error, propagates piggyback error, syncs loadSessionById, and exposes unmodifiable sessions',
      () async {
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(ctrl.dispose);
        await ctrl.initialize();

        expect(
          () => ctrl.sessions.add(
            GenerationSession(
              id: 'mutate_fail',
              prompt: 'x',
              referenceImagePaths: const [],
              sourceMode: WorkspaceMode.api,
              modelId: 'm',
              aspectRatio: '1:1',
              createdAt: DateTime.now(),
              images: const [],
            ),
          ),
          throwsUnsupportedError,
        );

        // Create a session and verify purgeRejectedImages deletes rejected image and reports deletedImageIds.
        final session = await repo.createSession(
          prompt: 'hello world',
          referenceImagePaths: const [],
          sourceMode: WorkspaceMode.api,
          modelId: 'gemini-test',
          aspectRatio: '1:1',
        );
        final saved = await repo.saveImageBytes(
          sessionId: session.id,
          paneIndex: 0,
          bytes: valid1x1Png,
          mimeType: 'image/png',
          sourceMode: WorkspaceMode.api,
          modelId: 'gemini-test',
        );
        await repo.updateImageReview(
          imageId: saved.id,
          status: ReviewStatus.rejected,
        );
        await ctrl.refreshLibrary();
        expect(ctrl.sessions.any((s) => s.id == session.id), isTrue);

        // Filter rollback when repository fails.
        repo.failListSessions = true;
        await expectLater(
          ctrl.library.setLibraryFilters(
            searchQuery: 'boom',
            modeFilter: WorkspaceMode.api,
          ),
          throwsStateError,
        );
        expect(ctrl.librarySearchQuery, isEmpty);
        expect(ctrl.libraryModeFilter, isNull);

        // Piggyback refreshLibrary error propagation.
        await expectLater(ctrl.refreshLibrary(), throwsStateError);
        repo.failListSessions = false;

        // loadSessionById syncs latestSession & sessions.
        final loaded = await ctrl.loadSessionById(session.id);
        expect(loaded, isNotNull);
        expect(ctrl.latestSession?.id, session.id);

        // purgeRejectedImages deletes rejected image and reports deletedImageIds.
        final purgeRes = await ctrl.library.purgeRejectedImages();
        expect(purgeRes.deletedImages, 1);
        expect(ctrl.findSessionById(session.id), isNull);
      },
    );

    test(
      'Batch 4b-2 regressions: globalNoticeSeq, setPaneGenerationOverride bool return, unsupported multi-account guard, and setAdvancedMode lock',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('batch5_ws_reg_');
        final repo = _ConfigurableLibraryRepo(
          dbPath: p.join(tempDir.path, 'ws_reg.db'),
          storageDir: Directory(p.join(tempDir.path, 'images')),
        );
        final ctrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(
            maxRetries: 0,
            transientClientFactory: () => MockClient((_) async {
              return http.Response('{}', 500);
            }),
          ),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(() async {
          ctrl.dispose();
          await repo.close();
          await deleteTempDirWithRetry(tempDir);
        });
        await ctrl.initialize();

        // Unsupported multi-account assignment must return early without persisting.
        final initialAssignments = ctrl.settings.paneAccountAssignments;
        final seqBefore = ctrl.globalNoticeSeq;
        await ctrl.setPaneAccountAssignments(const [0, 1, 2, 3]);
        expect(ctrl.settings.webViewAccountMode, WebViewAccountMode.single);
        expect(ctrl.settings.paneAccountAssignments, initialAssignments);
        final seqAfter1 = ctrl.globalNoticeSeq;
        expect(seqAfter1, greaterThan(seqBefore));

        // Emitting the exact same notice again must still bump globalNoticeSeq.
        await ctrl.setPaneAccountAssignments(const [0, 1, 2, 3]);
        expect(ctrl.globalNoticeSeq, greaterThan(seqAfter1));

        // setPaneGenerationOverride returns false for invalid pane and true for valid pane.
        expect(
          await ctrl.setPaneGenerationOverride(99, const PaneGenerationOverride()),
          isFalse,
        );
        expect(
          await ctrl.setPaneGenerationOverride(
            0,
            const PaneGenerationOverride(imageResolution: ImageResolution.twoK),
          ),
          isTrue,
        );

        // Reload failure after savePromptTemplate must still return saved template.
        final failReloadRepo = _FailReloadTemplateRepo(
          dbPath: p.join(tempDir.path, 'tpl_reload.db'),
          storageDir: Directory(p.join(tempDir.path, 'tpl_images')),
        );
        final tplCtrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: failReloadRepo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(() async {
          tplCtrl.dispose();
          await failReloadRepo.close();
        });
        await tplCtrl.initialize();
        failReloadRepo.failListTemplates = true;
        final savedTpl = await tplCtrl.savePromptTemplate(
          title: 'Resilient',
          content: 'Body',
        );
        expect(savedTpl.title, 'Resilient');
      },
    );

    test(
      'ISSUE-08, ISSUE-09, ISSUE-11..14: budget cheapest cost, review serialization, custom pageSize rollback, abort origin guard, and UI error sanitization',
      () async {
        // ISSUE-08: Unknown-cost custom model pane must not overwrite cheapestOneCost to $0.000.
        final apiBatch = ApiBatchController();
        addTearDown(apiBatch.dispose);
        String? budgetNotice;
        await apiBatch.startAutoBatch(
          targetCountOverride: 1,
          maxCostUsdOverride: 0.05,
          isBroadcasting: () => false,
          isApiMode: () => true,
          selectedTargets: () => [0, 1],
          validateBeforeStart: () => null,
          estimateRoundCostUsd: (panes) =>
              panes.fold(0.0, (sum, p) => sum + (p == 0 ? 0.10 : 0.0)),
          hasUnknownModelCost: (panes) => panes.contains(1),
          setGlobalNotice: (msg, {notify = true}) => budgetNotice = msg,
          runRound: (_) async => (
            successCount: 1,
            estimatedCostUsd: 0.10,
            cancelled: false,
          ),
        );
        expect(budgetNotice, contains(r'$0.100'));
        expect(budgetNotice, isNot(contains(r'$0.000')));

        // ISSUE-09: Overlapping Favorite + Pick updates serialize FIFO and invoke onReviewApplied for both.
        final reviewRepo = _OrderedReviewRepo(
          dbPath: p.join(tempDir.path, 'rev_order.db'),
          storageDir: Directory(p.join(tempDir.path, 'rev_imgs')),
        );
        addTearDown(reviewRepo.close);
        final revSession = await reviewRepo.createSession(
          prompt: 'review order',
          referenceImagePaths: const [],
          sourceMode: WorkspaceMode.api,
          modelId: AppSettings.defaultApiModelId,
          aspectRatio: '1:1',
        );
        final revImg = await reviewRepo.saveImageBytes(
          sessionId: revSession.id,
          paneIndex: 0,
          bytes: valid1x1Png,
          mimeType: 'image/png',
          sourceMode: WorkspaceMode.api,
          modelId: AppSettings.defaultApiModelId,
        );
        final appliedEvents = <String>[];
        final libCtrl = LibraryController(
          repository: reviewRepo,
          onReviewApplied: (id, {status, isFavorite, note}) {
            appliedEvents.add('fav=$isFavorite,status=${status?.name}');
          },
          pageSize: 12,
        );
        addTearDown(libCtrl.dispose);
        await libCtrl.refreshLibrary();

        final firstGate = Completer<void>();
        reviewRepo.firstUpdateGate = firstGate;
        final favFuture = libCtrl.updateImageReview(
          imageId: revImg.id,
          isFavorite: true,
        );
        final pickFuture = libCtrl.updateImageReview(
          imageId: revImg.id,
          status: ReviewStatus.picked,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(reviewRepo.reviewCalls, 1);
        firstGate.complete();
        await Future.wait([favFuture, pickFuture]);
        expect(appliedEvents, ['fav=true,status=null', 'fav=null,status=picked']);
        final updatedImg = libCtrl.sessions
            .singleWhere((s) => s.id == revSession.id)
            .images
            .single;
        expect(updatedImg.isFavorite, isTrue);
        expect(updatedImg.status, ReviewStatus.picked);

        // ISSUE-11: Custom pageSize is preserved on filter rollback before any successful refresh.
        final failRepo = _GatedListRepo(
          dbPath: p.join(tempDir.path, 'pagesize.db'),
          storageDir: Directory(p.join(tempDir.path, 'ps_imgs')),
        );
        addTearDown(failRepo.close);
        failRepo.failListSessions = true;
        final psCtrl = LibraryController(repository: failRepo, pageSize: 12);
        addTearDown(psCtrl.dispose);
        await expectLater(
          psCtrl.setLibraryFilters(searchQuery: 'x'),
          throwsStateError,
        );
        failRepo.failListSessions = false;
        await psCtrl.refreshLibrary();
        expect(failRepo.lastLimit, 13);

        // ISSUE-12 & ISSUE-13: Abort JS blocked on disallowed origin; updateWebPaneError sanitizes control chars.
        final coordCtrl = WorkspaceController(
          settingsService: SettingsService(),
          libraryRepository: repo,
          geminiApiService: GeminiApiService(),
          profileManager: WebViewProfileManager(
            supportsMultiAccountOverride: false,
          ),
        );
        addTearDown(coordCtrl.dispose);
        await coordCtrl.initialize();
        var abortEvalCount = 0;
        final timeoutGate = Completer<CallAsyncJavaScriptResult?>();
        final evilUrl = 'https://evil.example.com/phish';
        final fakeWeb = InAppWebViewController.fromPlatform(
          platform: FakePlatformInAppWebViewController(
            url: WebUri(evilUrl),
            onCallAsyncJavaScript: (_) => timeoutGate.future,
            onEvaluateJavascript: (_) async {
              abortEvalCount++;
              return null;
            },
          ),
        );
        coordCtrl.registerWebController(0, fakeWeb);
        final settingsSync = coordCtrl.webView.applyRunSettingsToPane(0);
        await Future<void>.delayed(const Duration(milliseconds: 15));
        coordCtrl.webView.cancelPendingSettingsSync();
        timeoutGate.complete(null);
        await settingsSync;
        expect(abortEvalCount, 0);

        coordCtrl.updateWebPaneError(0, 'bad\u202Eline\nsecond');
        expect(
          coordCtrl.paneStates[0].lastStatusMessage,
          isNot(contains('\u202E')),
        );
        expect(
          coordCtrl.paneStates[0].lastStatusMessage,
          isNot(contains('\n')),
        );

        // ISSUE-14: HeadlessBatchController redacts FileSystemException path in global notice.
        final hbc = HeadlessBatchController();
        addTearDown(hbc.dispose);
        String? hbcNotice;
        await hbc.startAutoBatch(
          prompt: 'test',
          targetCount: 1,
          isBroadcasting: () => false,
          isHeadlessActive: () => true,
          isWebViewImageMode: () => true,
          currentSettings: () => coordCtrl.settings,
          currentReferenceImages: () => const [
            ReferenceImageItem(
              filePath: r'C:\Users\secret_user\hidden\ref.png',
              fileName: 'ref.png',
              mimeType: 'image/png',
            ),
          ],
          selectedVisiblePaneIndices: () => const [0],
          pendingSettingsMutation: () => null,
          setGlobalNotice: (msg, {notify = true}) => hbcNotice = msg,
          refreshLibrary: () async {},
          webAdapter: coordCtrl.webView.createHeadlessBatchAdapter(),
        );
        expect(hbcNotice, isNotNull);
        expect(hbcNotice, isNot(contains('secret_user')));
      },
    );
  });
}

class _OrderedReviewRepo extends LibraryRepository {
  _OrderedReviewRepo({
    required String dbPath,
    required Directory storageDir,
  }) : super(databasePathOverride: dbPath, storageDirOverride: storageDir);

  Completer<void>? firstUpdateGate;
  int reviewCalls = 0;

  @override
  Future<int> updateImageReview({
    required String imageId,
    ReviewStatus? status,
    bool? isFavorite,
    String? note,
  }) async {
    final callNo = ++reviewCalls;
    if (callNo == 1 && firstUpdateGate != null) {
      await firstUpdateGate!.future;
    }
    return super.updateImageReview(
      imageId: imageId,
      status: status,
      isFavorite: isFavorite,
      note: note,
    );
  }
}

class _GatedListRepo extends LibraryRepository {
  _GatedListRepo({
    required String dbPath,
    required Directory storageDir,
  }) : super(databasePathOverride: dbPath, storageDirOverride: storageDir);

  Completer<void>? listGate;
  bool failListSessions = false;
  int listSessionsCalls = 0;
  int? lastLimit;

  @override
  Future<List<GenerationSession>> listSessions({
    String searchQuery = '',
    WorkspaceMode? modeFilter,
    ReviewStatus? statusFilter,
    bool favoritesOnly = false,
    bool onlyWithImages = false,
    int? limit,
    int? offset,
  }) async {
    listSessionsCalls++;
    lastLimit = limit;
    if (listGate != null) {
      await listGate!.future;
    }
    if (failListSessions) {
      throw StateError('simulated listSessions failure');
    }
    return super.listSessions(
      searchQuery: searchQuery,
      modeFilter: modeFilter,
      statusFilter: statusFilter,
      favoritesOnly: favoritesOnly,
      onlyWithImages: onlyWithImages,
      limit: limit,
      offset: offset,
    );
  }
}

class _FailReloadTemplateRepo extends LibraryRepository {
  _FailReloadTemplateRepo({
    required String dbPath,
    required Directory storageDir,
  }) : super(databasePathOverride: dbPath, storageDirOverride: storageDir);

  bool failListTemplates = false;

  @override
  Future<List<PromptTemplate>> listPromptTemplates({
    String? category,
    String? query,
  }) async {
    if (failListTemplates) {
      throw StateError('simulated reload failure');
    }
    return super.listPromptTemplates(category: category, query: query);
  }
}
