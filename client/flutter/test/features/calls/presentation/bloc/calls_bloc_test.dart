import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:charo_messenger/core/domain/charo_repository.dart';
import 'package:charo_messenger/core/network/ws_client.dart';
import 'package:charo_messenger/features/calls/data/call_history_service.dart';
import 'package:charo_messenger/features/calls/data/call_item.dart';
import 'package:charo_messenger/features/calls/presentation/bloc/calls_bloc.dart';

class MockCharoRepository extends Mock implements CharoRepository {}
class MockWsClient extends Mock implements WsClient {}

CallItem _item(
  String id,
  String name, {
  String direction = 'outgoing',
  String status = 'ended',
  int? duration,
}) =>
    CallItem(
      id: id,
      name: name,
      type: 'voice',
      direction: direction,
      status: status,
      time: DateTime.now(),
      duration: duration,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCharoRepository repository;
  late MockWsClient wsClient;

  setUp(() {
    // CallHistoryService живёт в SharedPreferences — в тестах обязателен
    // mock, иначе record/load молча не работают.
    SharedPreferences.setMockInitialValues({});
    repository = MockCharoRepository();
    wsClient = MockWsClient();
    when(() => repository.getCallsHistory())
        .thenAnswer((_) async => <CallItem>[]);
  });

  group('CallsBloc', () {
    test('initial state is CallsInitial', () {
      final bloc = CallsBloc(repository: repository, wsClient: wsClient);
      expect(bloc.state, isA<CallsInitial>());
      bloc.close();
    });

    test('CallsLoadRequested emits CallsLoaded', () async {
      final bloc = CallsBloc(repository: repository, wsClient: wsClient);
      final states = <CallsState>[];
      bloc.stream.listen(states.add);

      bloc.add(CallsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 500));

      expect(states.where((s) => s is CallsLoaded), isNotEmpty);
      bloc.close();
    });

    test('серверная история мержится с локальной без дублей', () async {
      // Локальная запись от предыдущего звонка
      await CallHistoryService.record(_item('call-local', 'Локальный'));

      // Сервер знает тот же звонок (по id) + ещё один
      when(() => repository.getCallsHistory()).thenAnswer(
        (_) async => [
          _item('call-local', 'Сервер (точно)', duration: 7),
          _item('call-server', 'Серверный', direction: 'incoming'),
        ],
      );

      final bloc = CallsBloc(repository: repository, wsClient: wsClient);
      bloc.add(CallsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 500));

      final state = bloc.state;
      expect(state, isA<CallsLoaded>());
      final calls = (state as CallsLoaded).calls;
      expect(calls.where((c) => c.id == 'call-local').length, 1,
          reason: 'Дублей по id быть не должно');
      expect(
        calls.firstWhere((c) => c.id == 'call-local').name,
        'Сервер (точно)',
        reason: 'Серверная запись приоритетнее локальной',
      );
      expect(calls.any((c) => c.id == 'call-server'), isTrue);

      bloc.close();
    });

    test('сбой сервера не затирает локальную историю', () async {
      await CallHistoryService.record(_item('call-offline', 'Офлайн-звонок'));

      when(() => repository.getCallsHistory())
          .thenThrow(Exception('server down'));

      final bloc = CallsBloc(repository: repository, wsClient: wsClient);
      bloc.add(CallsLoadRequested());
      await Future.delayed(const Duration(milliseconds: 500));

      final state = bloc.state;
      expect(state, isA<CallsLoaded>());
      expect(
        (state as CallsLoaded).calls.any((c) => c.id == 'call-offline'),
        isTrue,
        reason: 'Локальная история остаётся видна при сбое сервера',
      );

      bloc.close();
    });
  });

  group('CallHistoryService', () {
    test('record + load: upsert по id, новые сверху', () async {
      await CallHistoryService.record(_item('h1', 'Первый'));

      // Тот же id — обновление, не дубль
      await CallHistoryService.record(_item('h1', 'Первый (обновлён)', duration: 42));

      await CallHistoryService.record(
          _item('h2', 'Второй', direction: 'incoming', status: 'missed'));

      final list = await CallHistoryService.load();
      expect(list.length, 2, reason: 'upsert по id не должен плодить дублей');
      expect(list.first.id, 'h2', reason: 'Новые звонки — сверху');
      final h1 = list.firstWhere((c) => c.id == 'h1');
      expect(h1.name, 'Первый (обновлён)');
      expect(h1.duration, 42);
    });
  });
}
