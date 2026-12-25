// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/network/api_client.dart' show CharoApiException;
import '../../../../core/network/ws_client.dart';
import '../../../../core/services/autonomous_service.dart';
import '../../data/call_history_service.dart';
import '../../data/call_item.dart';

// Events
sealed class CallsEvent extends Equatable {
  @override
  List<Object?> get props => [];
}

final class CallsLoadRequested extends CallsEvent {}

final class CallsCallInitiated extends CallsEvent {
  final String targetUserId;
  final bool isVideo;
  CallsCallInitiated({required this.targetUserId, required this.isVideo});
  @override
  List<Object?> get props => [targetUserId, isVideo];
}

// States
sealed class CallsState extends Equatable {
  @override
  List<Object?> get props => [];
}

final class CallsInitial extends CallsState {}

final class CallsLoading extends CallsState {}

final class CallsLoaded extends CallsState {
  final List<CallItem> calls;
  CallsLoaded({required this.calls});
  @override
  List<Object?> get props => [calls];
}

final class CallsError extends CallsState {
  final String message;
  CallsError({required this.message});
  @override
  List<Object?> get props => [message];
}

// BLoC
class CallsBloc extends Bloc<CallsEvent, CallsState> {
  final CharoRepository _repository;
  final WsClient _wsClient;

  CallsBloc({required CharoRepository repository, required WsClient wsClient})
    : _repository = repository,
      _wsClient = wsClient,
      super(CallsInitial()) {
    on<CallsLoadRequested>(_onLoadRequested);
    on<CallsCallInitiated>(_onCallInitiated);
  }

  Future<void> _onLoadRequested(
    CallsLoadRequested event,
    Emitter<CallsState> emit,
  ) async {
    // 1. Локальная история — мгновенно (офлайн и холодный старт хостинга
    //    больше не показывают пустую вкладку: звонки записываются на
    //    устройстве в момент события). Даже пустая — сразу, чтобы UI
    //    не висел в спиннере до ответа сервера.
    final local = await CallHistoryService.load();
    emit(CallsLoaded(calls: local));

    // Автономный режим: истории звонков на сервере нет — локальной и
    // достаточно.
    if (await AutonomousService.isActive()) return;

    try {
      final calls = await _repository.getCallsHistory();
      // Сервер знает больше (точные имена, статусы) — мержим поверх
      // локальной: серверные записи приоритетны, локальные добавляются.
      emit(CallsLoaded(calls: _mergeCalls(calls, local)));
    } on CharoApiException catch (e) {
      // Сервер недоступен (холодный старт/офлайн) — остаёмся на локальной
      // истории; ошибку показываем, только когда показать больше нечего.
      if (local.isEmpty) emit(CallsError(message: e.message));
    } catch (_) {
      // Тихо: локальная история уже показана.
    }
  }

  /// Серверные записи приоритетнее локальных (богаче данные), локальные
  /// добавляются, только если их нет на сервере; сортировка по времени.
  List<CallItem> _mergeCalls(List<CallItem> server, List<CallItem> local) {
    final byId = <String, CallItem>{};
    for (final c in local) {
      if (c.id.isNotEmpty) byId[c.id] = c;
    }
    for (final c in server) {
      if (c.id.isNotEmpty) byId[c.id] = c;
    }
    final items = byId.values.toList()
      ..sort((a, b) => b.time.compareTo(a.time));
    return items;
  }

  void _onCallInitiated(CallsCallInitiated event, Emitter<CallsState> emit) {
    _wsClient.send('call.initiate', {
      'targetUserId': event.targetUserId,
      'type': event.isVideo ? 'video' : 'voice',
    });
  }
}
