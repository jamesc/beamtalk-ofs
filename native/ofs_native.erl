%% Copyright 2026 ofs authors
%% SPDX-License-Identifier: Apache-2.0

-module(ofs_native).

-moduledoc """
Native helpers for the `ofs` loader.

Three jobs that the Beamtalk standard library cannot do:

* `scanTree:` walks a directory with `file:read_link_info/1`, so symlinks
  are reported and never followed. Entries it cannot list or read are
  reported, not dropped.
* `yamlError:` and `yamlErrorFrom:` report a YAML error with its line and
  cause. Tokenising runs in a process with a time and heap limit, because
  yamerl 0.10.0 can loop forever on some unfinished input (`a: [:`).
* `duplicateKeys:` finds repeated mapping keys. yamerl keeps the last value
  of a repeated key without complaint (verified on yamerl 0.10.0, in both
  simple and detailed construction), so the `ofs` loader scans yamerl's
  token stream itself.
""".

-export(['scanTree:'/1, 'duplicateKeys:'/1, 'yamlError:'/1, 'yamlErrorFrom:'/1]).
-export([scanTree/1, duplicateKeys/1, yamlError/1, yamlErrorFrom/1]).

-include_lib("kernel/include/file.hrl").
-include_lib("beamtalk_runtime/include/beamtalk.hrl").

-define(TOKENIZE_TIMEOUT_MS, 5000).

-doc """
Walk `Root` without following symlinks.

Returns `#{files, symlinks, special, unreadable}`, each a sorted list of
`/`-separated paths relative to `Root`:

* `files`: regular files.
* `symlinks`: symlinks to a file or a directory; never entered.
* `special`: FIFOs, sockets, devices and other non-regular files.
* `unreadable`: directories that cannot be listed, and entries whose names
  are not valid UTF-8 (shown with their bytes read as Latin-1).

A directory that cannot be listed does not stop the walk. Raises a
`#beamtalk_error{}` only when `Root` itself is not a readable directory.
""".
-spec 'scanTree:'(binary() | beamtalk_string:t()) -> map().
'scanTree:'(Root) -> scanTree(Root).

-doc "Same as `'scanTree:'/1`; the dispatch entry point.".
-spec scanTree(binary() | beamtalk_string:t()) -> map().
scanTree({beamtalk_string, Root}) when is_binary(Root) ->
    scanTree(Root);
scanTree(Root) when is_binary(Root) ->
    case file:read_link_info(Root) of
        {ok, #file_info{type = directory}} ->
            case file:list_dir_all(Root) of
                {ok, _} ->
                    {Files, Links, Special, Bad} = walk(Root, <<>>, {[], [], [], []}),
                    #{
                        files => strings(Files),
                        symlinks => strings(Links),
                        special => strings(Special),
                        unreadable => strings(Bad)
                    };
                {error, Reason} ->
                    raise(io_error, 'scanTree:', <<"Cannot read directory">>, #{
                        path => Root, reason => Reason
                    })
            end;
        {ok, #file_info{type = symlink}} ->
            #{files => [], symlinks => strings([<<".">>]), special => [], unreadable => []};
        {ok, _} ->
            raise(io_error, 'scanTree:', <<"Not a directory">>, #{path => Root});
        {error, Reason} ->
            raise(io_error, 'scanTree:', <<"Cannot read directory">>, #{
                path => Root, reason => Reason
            })
    end;
scanTree(_) ->
    raise(type_error, 'scanTree:', <<"Argument must be a String">>, #{}).

strings(Bins) -> [beamtalk_primitive:string_from_binary(B) || B <- lists:sort(Bins)].

walk(Root, Rel, Acc) ->
    case file:list_dir_all(join(Root, Rel)) of
        {ok, Names} ->
            lists:foldl(fun(Name, A) -> entry(Root, Rel, raw(Name), A) end, Acc, Names);
        {error, _} ->
            {F, L, S, U} = Acc,
            {F, L, S, [display(Rel) | U]}
    end.

entry(Root, Rel, Name, {F, L, S, U} = Acc) ->
    ChildRel = join(Rel, Name),
    case valid_utf8(Name) of
        false ->
            {F, L, S, [display(ChildRel) | U]};
        true ->
            case file:read_link_info(join(Root, ChildRel)) of
                {ok, #file_info{type = symlink}} -> {F, [ChildRel | L], S, U};
                {ok, #file_info{type = directory}} -> walk(Root, ChildRel, Acc);
                {ok, #file_info{type = regular}} -> {[ChildRel | F], L, S, U};
                {ok, _} -> {F, L, [ChildRel | S], U};
                {error, _} -> {F, L, S, [ChildRel | U]}
            end
    end.

%% list_dir_all returns names as the OS gave them: a string, or a binary
%% when the name is not valid in the native encoding. Take the raw bytes.
raw(Name) when is_binary(Name) -> Name;
raw(Name) -> unicode:characters_to_binary(Name, unicode, file:native_name_encoding()).

valid_utf8(Bin) -> is_binary(unicode:characters_to_binary(Bin, utf8, utf8)).

display(Bin) ->
    case valid_utf8(Bin) of
        true -> Bin;
        false -> unicode:characters_to_binary(Bin, latin1, utf8)
    end.

join(<<>>, B) -> B;
join(A, B) -> <<A/binary, "/", B/binary>>.

-doc """
Find repeated keys in YAML mappings.

Returns a list of `#{key => Key, line => Line}`, one per repeated occurrence
(the second and later), in document order, where `Line` is 1-based. Only
scalar keys are compared, by their text, within one mapping. Text that yamerl
cannot fully tokenise is scanned up to the point of failure, so duplicates
before a syntax error are still found.
""".
-spec 'duplicateKeys:'(binary() | beamtalk_string:t()) -> [map()].
'duplicateKeys:'(Text) -> duplicateKeys(Text).

-doc "Same as `'duplicateKeys:'/1`; the dispatch entry point.".
-spec duplicateKeys(binary() | beamtalk_string:t()) -> [map()].
duplicateKeys({beamtalk_string, Text}) when is_binary(Text) ->
    duplicateKeys(Text);
duplicateKeys(Text) when is_binary(Text) ->
    {Tokens, _Error} = tokenize(Text),
    [
        #{key => beamtalk_primitive:string_from_binary(Key), line => Line}
     || {Key, Line} <- scan(Tokens, [], [])
    ];
duplicateKeys(_) ->
    raise(type_error, 'duplicateKeys:', <<"Argument must be a String">>, #{}).

-doc """
The first syntax error of a YAML text, or `nil` when it tokenises cleanly.

Returns `#{line => Line, message => Message}` (1-based line).
""".
-spec 'yamlError:'(binary() | beamtalk_string:t()) -> map() | nil.
'yamlError:'(Text) -> yamlError(Text).

-doc "Same as `'yamlError:'/1`; the dispatch entry point.".
-spec yamlError(binary() | beamtalk_string:t()) -> map() | nil.
yamlError({beamtalk_string, Text}) when is_binary(Text) ->
    yamlError(Text);
yamlError(Text) when is_binary(Text) ->
    case tokenize(Text) of
        {_, none} ->
            nil;
        {_, {yamerl_exception, Errors}} ->
            problem(Errors);
        {_, limit} ->
            #{
                line => 1,
                message => beamtalk_primitive:string_from_binary(
                    <<"YAML parser did not finish (input is malformed or too complex)">>
                )
            };
        {_, Other} ->
            #{
                line => 1,
                message => beamtalk_primitive:string_from_binary(
                    iolist_to_binary(io_lib:format("~tp", [Other]))
                )
            }
    end;
yamlError(_) ->
    raise(type_error, 'yamlError:', <<"Argument must be a String">>, #{}).

-doc """
The error inside a `Yaml parse:` failure, from the `details` of its `Error`.

Returns `#{line, message}` like `'yamlError:'/1`, or `nil` when the details
hold no yamerl error.
""".
-spec 'yamlErrorFrom:'(term()) -> map() | nil.
'yamlErrorFrom:'(Details) -> yamlErrorFrom(Details).

-doc "Same as `'yamlErrorFrom:'/1`; the dispatch entry point.".
-spec yamlErrorFrom(term()) -> map() | nil.
yamlErrorFrom(#{reason := {yamerl_exception, Errors}}) when is_list(Errors), Errors =/= [] ->
    problem(Errors);
yamlErrorFrom(_) ->
    nil.

%% Prefer an error over a warning.
problem(Errors) ->
    Pick =
        case [E || E <- Errors, element(2, E) =:= error] of
            [First | _] -> First;
            [] -> hd(Errors)
        end,
    {yamerl_parsing_error, _, Msg, Line, _, _, _, _} = Pick,
    #{
        line => Line,
        message => beamtalk_primitive:string_from_binary(unicode:characters_to_binary(Msg))
    }.

%% Tokens seen so far (in order) and the error that stopped tokenising, or none.
tokenize(Text) ->
    Parent = self(),
    Tag = make_ref(),
    {Pid, Mon} = spawn_opt(
        fun() -> Parent ! {Tag, tokenize_(Text)} end,
        [monitor, {max_heap_size, #{size => 20000000, kill => true, error_logger => false}}]
    ),
    receive
        {Tag, Result} ->
            erlang:demonitor(Mon, [flush]),
            Result;
        {'DOWN', Mon, process, Pid, _} ->
            {[], limit}
    after ?TOKENIZE_TIMEOUT_MS ->
        exit(Pid, kill),
        erlang:demonitor(Mon, [flush]),
        receive
            {Tag, _} -> ok
        after 0 -> ok
        end,
        {[], limit}
    end.

tokenize_(Text) ->
    _ = application:ensure_all_started(yamerl),
    Ref = make_ref(),
    Collect = fun(Token) ->
        put(Ref, [Token | get_tokens(Ref)]),
        ok
    end,
    Error =
        try
            _ = yamerl_parser:string(unicode:characters_to_list(Text), [{token_fun, Collect}]),
            none
        catch
            throw:{yamerl_exception, _} = E -> E;
            _:Other -> Other
        end,
    {lists:reverse(get_tokens(Ref)), Error}.

get_tokens(Ref) ->
    case get(Ref) of
        undefined -> [];
        Tokens -> Tokens
    end.

%% Stack frames: {map, ExpectKey :: boolean(), Seen :: #{binary() => true}} | seq.
%% Returns [{Key, Line}] newest first.
scan([], _Stack, Acc) ->
    lists:reverse(Acc);
scan([{yamerl_collection_start, _, _, _, _, mapping} | T], Stack, Acc) ->
    scan(T, [{map, false, #{}} | Stack], Acc);
scan([{yamerl_collection_start, _, _, _, _, sequence} | T], Stack, Acc) ->
    scan(T, [seq | Stack], Acc);
scan([{yamerl_collection_end, _, _, _, _} | T], [_ | Stack], Acc) ->
    scan(T, Stack, Acc);
scan([{yamerl_mapping_key, _, _} | T], [{map, _, Seen} | Stack], Acc) ->
    scan(T, [{map, true, Seen} | Stack], Acc);
scan([{yamerl_mapping_value, _, _} | T], [{map, _, Seen} | Stack], Acc) ->
    scan(T, [{map, false, Seen} | Stack], Acc);
scan([{yamerl_scalar, Line, _, _, _, _, Text} | T], [{map, true, Seen} | Stack], Acc) ->
    Key = unicode:characters_to_binary(Text),
    case maps:is_key(Key, Seen) of
        true ->
            scan(T, [{map, true, Seen} | Stack], [{Key, Line} | Acc]);
        false ->
            scan(T, [{map, true, Seen#{Key => true}} | Stack], Acc)
    end;
scan([_ | T], Stack, Acc) ->
    scan(T, Stack, Acc).

raise(Kind, Selector, Hint, Details) ->
    E0 = beamtalk_error:new(Kind, 'Ofs'),
    E1 = beamtalk_error:with_selector(E0, Selector),
    E2 = beamtalk_error:with_details(E1, Details),
    beamtalk_error:raise(beamtalk_error:with_hint(E2, Hint)).
