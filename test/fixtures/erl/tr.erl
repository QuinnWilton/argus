%% A module whose name is the tag the disassembler gives a typed
%% register, `{tr, Register, Type}`: its local calls and its funs name
%% their target as `{tr, Name, Arity}`.
-module(tr).
-export([a/1, c/1]).

a(X) -> b(X) + 1.

b(X) -> X.

c(L) -> lists:map(fun b/1, L).
