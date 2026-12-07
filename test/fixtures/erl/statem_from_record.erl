%% A gen_statem that keeps `From` in a field of its data record and
%% answers when the work comes back: `Data#data{from = From}` is one
%% `update_record` instruction, which keeps `From` as a tuple built with
%% it does (issue 18).
-module(statem_from_record).
-behaviour(gen_statem).

-export([callback_mode/0, init/1, handle_event/4]).

-record(data, {from, jobs = [], done = 0}).

callback_mode() -> handle_event_function.

init(_Args) -> {ok, idle, #data{}}.

handle_event({call, From}, {work, Job}, idle, Data) ->
    self() ! {done, Job},
    {next_state, busy, Data#data{from = From}};
handle_event(info, {done, Job}, busy, #data{from = From} = Data) ->
    {next_state, idle, Data#data{from = undefined}, [{reply, From, Job}]};
handle_event(info, _Message, _State, _Data) ->
    keep_state_and_data.
