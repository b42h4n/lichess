import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/id.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/evaluation_context.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/view/analysis/move_quality_badge.dart';

import '../../network/fake_http_client_factory.dart';
import '../../test_provider_scope.dart';

void main() {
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
    expect(find.text('Analyzing move…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Book move'), findsOneWidget);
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
    expect(find.text('Best move'), findsOneWidget);
  });
}
