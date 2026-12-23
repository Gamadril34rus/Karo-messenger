// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/domain/charo_repository.dart';
import '../../../../core/network/api_client.dart' show CharoApiException;
import '../../../../core/network/ws_client.dart';
import '../../../../core/services/autonomous_service.dart';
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
    emit(CallsLoading());
    // Автономный режим: истории звонков на сервере нет — показываем
    // пустой список вместо ошибки «нет подключения к серверу».
    if (await AutonomousService.isActive()) {
      emit(CallsLoaded(calls: const []));
      return;
    }
    try {
      final calls = await _repository.getCallsHistory();
      emit(CallsLoaded(calls: calls));
    } on CharoApiException catch (e) {
      emit(CallsError(message: e.message));
    } catch (_) {
      emit(CallsLoaded(calls: const []));
    }
  }

  void _onCallInitiated(CallsCallInitiated event, Emitter<CallsState> emit) {
    _wsClient.send('call.initiate', {
      'targetUserId': event.targetUserId,
      'type': event.isVideo ? 'video' : 'voice',
    });
  }
}
