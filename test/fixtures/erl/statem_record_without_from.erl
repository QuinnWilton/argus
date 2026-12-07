%% The twin of statem_from_record that updates another field: `From` is
%% in no record, and the call is never answered. Its last clause takes
%% whatever the others do not, a call while busy among them, and its head
%% is what places it.
-module(statem_record_without_from).
-behaviour(gen_statem).

-export([callback_mode/0, init/1, handle_event/4]).

-record(data, {from, jobs = [], done = 0}).

callback_mode() -> handle_event_function.

init(_Args) -> {ok, idle, #data{}}.

handle_event({call, _From}, {work, Job}, idle, #data{jobs = Jobs} = Data) ->
    self() ! {done, Job},
    {next_state, busy, Data#data{jobs = [Job | Jobs]}};
handle_event(info, {done, _Job}, busy, #data{done = Done} = Data) ->
    {next_state, idle, Data#data{done = Done + 1}};
handle_event(_Type, _Event, _State, _Data) ->
    keep_state_and_data.
