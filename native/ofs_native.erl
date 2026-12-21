%% Copyright 2026 ofs authors
%% SPDX-License-Identifier: Apache-2.0

-module(ofs_native).

-moduledoc """
Native helpers for the `ofs` loader.

Two jobs that the Beamtalk standard library cannot do:

* `scanTree:` walks a directory with `file:read_link_info/1`, so symlinks
  are reported and never followed.
* `duplicateKeys:` finds repeated mapping keys. yamerl keeps the last value
  of a repeated key without complaint (verified on yamerl 0.10.0, in both
  simple and detailed construction), so the `ofs` loader scans yamerl's
  token stream itself.
""".

-export(['scanTree:'/1, 'duplicateKeys:'/1]).
-export([scanTree/1, duplicateKeys/1]).

-include_lib("kernel/include/file.hrl").
-include_lib("beamtalk_runtime/include/beamtalk.hrl").

-doc """
Walk `Root` without following symlinks.

Returns `#{files => [Rel], symlinks => [Rel]}` with `/`-separated paths
relative to `Root`, sorted. A symlink (to a file or a directory) is listed
in `symlinks` and not entered. Raises a `#beamtalk_error{}` when `Root` is not
a directory or cannot be listed.
""".
-spec 'scanTree:'(binary() | beamtalk_string:t()) -> map().
'scanTree:'({beamtalk_string, Root}) when is_binary(Root) -> scanTree(Root);
'scanTree:'(Root) -> scanTree(Root).

-doc "Same as `'scanTree:'/1`; the dispatch entry point.".
-spec scanTree(binary() | beamtalk_string:t()) -> map().
scanTree({beamtalk_string, Root}) when is_binary(Root) ->
    scanTree(Root);
scanTree(Root) when is_binary(Root) ->
    case file:read_link_info(Root) of
        {ok, #file_info{type = directory}} ->
            {Files, Links} = walk(Root, <<>>, [], []),
            #{files => strings(lists:sort(Files)), symlinks => strings(lists:sort(Links))};
        {ok, #file_info{type = symlink}} ->
            #{files => [], symlinks => strings([<<".">>])};
        {ok, _} ->
            raise(io_error, 'scanTree:', <<"Not a directory">>, #{path => Root});
        {error, Reason} ->
            raise(io_error, 'scanTree:', <<"Cannot read directory">>, #{
                path => Root, reason => Reason
            })
    end;
scanTree(_) ->
    raise(type_error, 'scanTree:', <<"Argument must be a String">>, #{}).

strings(Bins) -> [beamtalk_primitive:string_from_binary(B) || B <- Bins].

walk(Root, Rel, Files, Links) ->
    Dir = join(Root, Rel),
    case file:list_dir(Dir) of
        {ok, Names} ->
            lists:foldl(
                fun(Name0, {F, L}) ->
                    Name = unicode:characters_to_binary(Name0),
                    ChildRel = join(Rel, Name),
                    case file:read_link_info(join(Root, ChildRel)) of
                        {ok, #file_info{type = symlink}} -> {F, [ChildRel | L]};
                        {ok, #file_info{type = directory}} -> walk(Root, ChildRel, F, L);
                        {ok, #file_info{type = regular}} -> {[ChildRel | F], L};
                        _ -> {F, L}
                    end
                end,
                {Files, Links},
                lists:sort(Names)
            );
        {error, Reason} ->
            raise(io_error, 'scanTree:', <<"Cannot read directory">>, #{
                path => Dir, reason => Reason
            })
    end.

join(<<>>, B) -> B;
join(A, B) -> <<A/binary, "/", B/binary>>.

-doc """
Find repeated keys in YAML mappings.

Returns a list of `#{key => Key, line => Line}`, one per repeated occurrence
(the second and later), in document order, where `Line` is 1-based. Text
that yamerl cannot tokenise yields `[]`; the YAML parse reports that error.
Only scalar keys are compared, by their text, within one mapping.
""".
-spec 'duplicateKeys:'(binary() | beamtalk_string:t()) -> [map()].
'duplicateKeys:'(Text) -> duplicateKeys(Text).

-doc "Same as `'duplicateKeys:'/1`; the dispatch entry point.".
-spec duplicateKeys(binary() | beamtalk_string:t()) -> [map()].
duplicateKeys({beamtalk_string, Text}) when is_binary(Text) ->
    duplicateKeys(Text);
duplicateKeys(Text) when is_binary(Text) ->
    _ = application:ensure_all_started(yamerl),
    Ref = make_ref(),
    Collect = fun(Token) ->
        put(Ref, [Token | get_tokens(Ref)]),
        ok
    end,
    try
        _ = yamerl_parser:string(unicode:characters_to_list(Text), [{token_fun, Collect}]),
        lists:reverse(scan(lists:reverse(get_tokens(Ref)), [], []))
    catch
        _:_ -> []
    after
        erase(Ref)
    end;
duplicateKeys(_) ->
    raise(type_error, 'duplicateKeys:', <<"Argument must be a String">>, #{}).

get_tokens(Ref) ->
    case get(Ref) of
        undefined -> [];
        Tokens -> Tokens
    end.

%% Stack frames: {map, ExpectKey :: boolean(), Seen :: #{binary() => true}} | seq.
scan([], _Stack, Acc) ->
    Acc;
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
            scan(T, [{map, true, Seen} | Stack], [
                #{key => beamtalk_primitive:string_from_binary(Key), line => Line} | Acc
            ]);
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
