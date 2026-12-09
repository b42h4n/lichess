import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/analysis/analysis_controller.dart';
import 'package:lichess_mobile/src/model/analysis/move_quality.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_preferences.dart';
import 'package:lichess_mobile/src/view/analysis/analysis_screen.dart';
import 'package:lichess_mobile/src/view/analysis/move_quality_badge.dart';

import '../../model/engine/fake_engine.dart';
import '../engine/test_engine_app.dart';

void main() {
  const pgn = 'e4 e5 Nf3';
  final options = AnalysisOptions.pgn(
    id: const StringId('standalone'),
    orientation: Side.white,
    pgn: pgn,
    isComputerAnalysisAllowed: true,
    variant: Variant.standard,
  );

  testWidgets('locally evaluates the selected move and both preceding positions', (tester) async {
    final engine = MultiPvEngine();
    await makeEngineTestApp(
      tester,
      pgn: pgn,
      stockfish: engine,
      isCloudEvalEnabled: false,
    );
    // Let the debouncer, both neighbour searches and the selected-position search finish.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    final state = container.read(analysisControllerProvider(options)).requireValue;
    final branches = state.root.branchesOn(state.currentPath).toList();
    expect(branches.length, 3);
    expect(branches[0].eval, isNotNull);
    expect(branches[1].eval, isNotNull);
    expect(branches[1].eval!.pvs.length, greaterThanOrEqualTo(2));
    expect(state.currentNode.eval, isNotNull);
    expect(
      qualityForPath(root: state.root, path: state.currentPath, currentEval: state.currentNode.eval),
      isNotNull,
    );
    expect(find.byType(MoveQualityBadge), findsOneWidget);
    final positions = engine.commands.where((command) => command.startsWith('position ')).toList();
    expect(positions.length, greaterThanOrEqualTo(3));
    expect(positions[0], contains('moves e2e4 e7e5'));
    expect(positions[1], contains('moves e2e4'));
    expect(positions[2], contains('moves e2e4 e7e5 g1f3'));
  });

  testWidgets('reuses completed neighbour evaluations when returning to a move', (tester) async {
    final engine = MultiPvEngine();
    await makeEngineTestApp(tester, pgn: pgn, stockfish: engine, isCloudEvalEnabled: false);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    final provider = analysisControllerProvider(options);
    final originalPath = container.read(provider).requireValue.currentPath;
    final notifier = container.read(provider.notifier);
    notifier.userJump(originalPath.penultimate);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final beforeReturn = engine.commands.where((command) => command.startsWith('position ')).length;
    notifier.userJump(originalPath);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final returnedCommands = engine.commands
        .where((command) => command.startsWith('position '))
        .skip(beforeReturn)
        .toList();
    expect(returnedCommands, hasLength(1));
    expect(returnedCommands.single, contains('moves e2e4 e7e5 g1f3'));
  });

  testWidgets('evaluates the initial position for the first move', (tester) async {
    final firstMoveOptions = AnalysisOptions.pgn(
      id: const StringId('standalone'),
      orientation: Side.white,
      pgn: 'e4',
      isComputerAnalysisAllowed: true,
      variant: Variant.standard,
    );
    await makeEngineTestApp(
      tester,
      pgn: 'e4',
      stockfish: MultiPvEngine(),
      isCloudEvalEnabled: false,
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    final state = container.read(analysisControllerProvider(firstMoveOptions)).requireValue;
    expect(state.root.eval, isNotNull);
    expect(state.currentNode.eval, isNotNull);
  });

  testWidgets('navigation cancels the old position queue', (tester) async {
    final engine = AnalysisTestEngine();
    await makeEngineTestApp(
      tester,
      pgn: pgn,
      stockfish: engine,
      isCloudEvalEnabled: false,
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    final notifier = container.read(analysisControllerProvider(options).notifier);
    final newPath = UciPath.fromUciMoves(['e2e4']);
    notifier.userJump(newPath);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(container.read(analysisControllerProvider(options)).requireValue.currentPath, newPath);
    expect(engine.stopCount, greaterThan(0));
    expect(engine.position?.fen, Chess.initial.fen);
    // A canceled queue must not continue to the original selected position.
    final oldPosition = Chess.initial
        .play(Move.parse('e2e4')!)
        .play(Move.parse('e7e5')!)
        .play(Move.parse('g1f3')!);
    expect(engine.requestedPositions, isNot(contains(oldPosition.fen)));
  });

  testWidgets('analysis requests two lines without changing the display preference', (tester) async {
    final engine = FakeEngine();
    await makeEngineTestApp(
      tester,
      stockfish: engine,
      numEvalLines: 0,
      isCloudEvalEnabled: false,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(engine.commands, contains('setoption name MultiPV value 2'));
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    expect(container.read(engineEvaluationPreferencesProvider).numEvalLines, 0);
  });

  testWidgets('a failed engine stops the local queue without inventing an evaluation', (
    tester,
  ) async {
    final engine = FakeEngine(startThrows: true);
    await makeEngineTestApp(
      tester,
      pgn: pgn,
      stockfish: engine,
      isCloudEvalEnabled: false,
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    final state = container.read(analysisControllerProvider(options)).requireValue;
    expect(engine.startCount, 1);
    expect(state.currentNode.eval, isNull);
    expect(find.byType(MoveQualityBadge), findsNothing);
  });

  testWidgets('turning the engine off cancels the neighbour queue', (tester) async {
    final engine = AnalysisTestEngine();
    await makeEngineTestApp(
      tester,
      pgn: pgn,
      stockfish: engine,
      isCloudEvalEnabled: false,
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.requestedPositions.length, 1);
    final container = ProviderScope.containerOf(tester.element(find.byType(AnalysisScreen)));
    container.read(analysisControllerProvider(options).notifier).toggleEngine();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.stopCount, greaterThan(0));
    expect(engine.requestedPositions.length, 1);
    expect(container.read(engineEvaluationPreferencesProvider).isEnabled, isFalse);
  });

  testWidgets('does not run local quality searches when computer analysis is forbidden', (
    tester,
  ) async {
    final engine = FakeEngine();
    await makeEngineTestApp(
      tester,
      pgn: pgn,
      stockfish: engine,
      isComputerAnalysisAllowed: false,
      isCloudEvalEnabled: false,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(engine.startCount, 0);
  });

  testWidgets('explicitly disabling the engine is still respected', (tester) async {
    final engine = FakeEngine();
    await makeEngineTestApp(
      tester,
      stockfish: engine,
      isEngineEnabled: false,
      isCloudEvalEnabled: false,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(engine.startCount, 0);
  });
}
