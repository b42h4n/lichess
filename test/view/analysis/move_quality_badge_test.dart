import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/analysis/move_quality.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_context.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/analysis/move_quality_badge.dart';
import 'package:material_ui/material_ui.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_provider_scope.dart';

void main() {
  test('badge is at the top-right of the destination square in either orientation', () {
    expect(
      moveQualityBadgeOffset(
        square: Square.e4,
        orientation: Side.white,
        boardSize: 800,
        badgeSize: 20,
      ),
      const Offset(480, 400),
    );
    expect(
      moveQualityBadgeOffset(
        square: Square.e4,
        orientation: Side.black,
        boardSize: 800,
        badgeSize: 20,
      ),
      const Offset(380, 300),
    );
  });

  testWidgets('shows the requested symbols and icons', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: MoveQualityBadge(quality: MoveQuality.blunder)),
    );
    expect(find.text('??'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: MoveQualityBadge(quality: MoveQuality.best)));
    expect(find.byIcon(Icons.star), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: MoveQualityBadge(quality: MoveQuality.book)));
    expect(find.byIcon(Icons.menu_book), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: MoveQualityBadge(quality: MoveQuality.good)));
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('shows a book badge for e5 without server analysis or cached evals', (tester) async {
    final root = Root.fromPgnMoves('e4 e5').view;
    final path = UciPath.fromUciMoves(['e2e4', 'e7e5']);
    final mockClient = MockClient((request) async {
      if (request.url.path == '/masters') {
        return http.Response(
          '{"white":1,"draws":0,"black":1,"moves":['
          '{"uci":"e7e5","san":"e5","white":1,"draws":0,"black":1}]}',
          200,
        );
      }
      return http.Response('', 404);
    });
    final app = await makeTestProviderScopeApp(
      tester,
      home: MoveQualityBadgeForPosition(
        root: root,
        currentPath: path,
        variant: Variant.standard,
        currentEval: null,
        filters: (
          context: EvaluationContext(
            id: const GameId('abcdefgh'),
            variant: Variant.standard,
            initialPosition: Chess.initial,
          ),
          path: path,
        ),
        allowCloudEvaluation: false,
      ),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => mockClient),
        ),
      },
    );
    await tester.pumpWidget(app);
    expect(find.byType(MoveQualityBadge), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.widget<MoveQualityBadge>(find.byType(MoveQualityBadge)).quality, MoveQuality.book);
  });

  testWidgets('shows unavailable instead of guessing when scores are missing', (tester) async {
    final root = Root.fromPgnMoves('e4 e5').view;
    final path = UciPath.fromUciMoves(['e2e4', 'e7e5']);
    final app = await makeTestProviderScopeApp(
      tester,
      home: MoveQualityBadgeForPosition(
        root: root,
        currentPath: path,
        variant: Variant.standard,
        currentEval: null,
        filters: (
          context: EvaluationContext(
            id: const GameId('abcdefgh'),
            variant: Variant.standard,
            initialPosition: Chess.initial,
          ),
          path: path,
        ),
        allowCloudEvaluation: false,
      ),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => MockClient((request) async => http.Response('', 404))),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(MoveQualityBadge), findsNothing);
    expect(find.byIcon(Icons.cloud_off), findsOneWidget);
  });

  testWidgets('uses cloud scores when there is no local score', (tester) async {
    final root = Root.fromPgnMoves('e4 e5').view;
    final path = UciPath.fromUciMoves(['e2e4', 'e7e5']);
    final branches = root.branchesOn(path).toList();
    final requestedFens = <String>[];
    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/cloud-eval') {
        final fen = request.url.queryParameters['fen']!;
        requestedFens.add(fen);
        final move = fen == branches.first.position.fen
            ? 'e7e5'
            : fen == branches.last.position.fen
            ? 'g1f3'
            : 'e2e4';
        return http.Response('{"depth":20,"knodes":1,"pvs":[{"moves":"$move","cp":20}]}', 200);
      }
      if (request.url.path == '/masters') {
        return http.Response('{"white":0,"draws":0,"black":0,"moves":[]}', 200);
      }
      return http.Response('', 404);
    });
    final app = await makeTestProviderScopeApp(
      tester,
      home: MoveQualityBadgeForPosition(
        root: root,
        currentPath: path,
        variant: Variant.standard,
        currentEval: null,
        filters: (
          context: EvaluationContext(
            id: const GameId('abcdefgh'),
            variant: Variant.standard,
            initialPosition: Chess.initial,
          ),
          path: path,
        ),
        allowCloudEvaluation: true,
      ),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => mockClient),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(requestedFens, contains(branches.first.position.fen));
    expect(requestedFens, contains(branches.last.position.fen));
    expect(tester.widget<MoveQualityBadge>(find.byType(MoveQualityBadge)).quality, MoveQuality.best);
  });

  testWidgets('uses a cloud parent score with the live current position score', (tester) async {
    final root = Root.fromPgnMoves('e4 e5').view;
    final path = UciPath.fromUciMoves(['e2e4', 'e7e5']);
    final currentEval = CloudEval(
      position: root.branchesOn(path).last.position,
      depth: 20,
      nodes: 1000,
      pvs: const IListConst([PvData(moves: IListConst(['g1f3']), cp: 20)]),
    );
    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/cloud-eval') {
        return http.Response(
          '{"depth":20,"knodes":1,"pvs":['
          '{"moves":"e7e5","cp":20},{"moves":"d7d5","cp":25}]}',
          200,
        );
      }
      if (request.url.path == '/masters') {
        return http.Response('{"white":0,"draws":0,"black":0,"moves":[]}', 200);
      }
      return http.Response('', 404);
    });
    final app = await makeTestProviderScopeApp(
      tester,
      home: MoveQualityBadgeForPosition(
        root: root,
        currentPath: path,
        variant: Variant.standard,
        currentEval: currentEval,
        filters: (
          context: EvaluationContext(
            id: const GameId('abcdefgh'),
            variant: Variant.standard,
            initialPosition: Chess.initial,
          ),
          path: path,
        ),
        allowCloudEvaluation: true,
      ),
      overrides: {
        httpClientFactoryProvider: httpClientFactoryProvider.overrideWith(
          (ref) => FakeHttpClientFactory(() => mockClient),
        ),
      },
    );
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(tester.widget<MoveQualityBadge>(find.byType(MoveQualityBadge)).quality, MoveQuality.best);
  });
}
