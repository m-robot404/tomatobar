import SwiftState

typealias TBStateMachine = StateMachine<TBStateMachineStates, TBStateMachineEvents>

enum TBStateMachineEvents: EventType {
    case startStop, timerFired, skipRest, pause, resume, discardPause, startShortBreak, startLongBreak
}

enum TBStateMachineStates: StateType {
    case idle, work, rest, paused
}
