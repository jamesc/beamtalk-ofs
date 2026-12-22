%% Copyright 2026 ofs authors
%% SPDX-License-Identifier: Apache-2.0

-module(ofs_native).

-moduledoc """
Native helper for the `ofs` loader.

`scanTree:` walks a directory with `file:read_link_info/1`, so symlinks are
reported and never followed, which the standard library cannot do. Entries it
cannot list or read are reported, not dropped.
""".

-export(['scanTree:'/1]).
-export([scanTree/1]).

-include_lib("kernel/include/file.hrl").
-include_lib("beamtalk_runtime/include/beamtalk.hrl").

-doc """
Walk `Root` without following symlinks.

Returns `#{files, symlinks, special, unreadable, executables, sizes}`. All but
`sizes` are sorted lists of `/`-separated paths relative to `Root`:

* `files`: regular files.
* `symlinks`: symlinks to a file or a directory; never entered.
* `special`: FIFOs, sockets, devices and other non-regular files.
* `unreadable`: directories that cannot be listed, and entries whose names
  are not valid UTF-8 (shown with their bytes read as Latin-1).
* `executables`: the regular files that their owner may execute.
* `sizes`: a map from each regular file to its size in bytes.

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
                        files => strings([F || {F, _, _} <- Files]),
                        executables => strings([F || {F, _, true} <- Files]),
                        sizes => maps:from_list([
                            {beamtalk_primitive:string_from_binary(F), Size}
                         || {F, Size, _} <- Files
                        ]),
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
            #{
                files => [],
                symlinks => strings([<<".">>]),
                special => [],
                unreadable => [],
                executables => [],
                sizes => #{}
            };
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
                {ok, #file_info{type = symlink}} ->
                    {F, [ChildRel | L], S, U};
                {ok, #file_info{type = directory}} ->
                    walk(Root, ChildRel, Acc);
                {ok, #file_info{type = regular, size = Size, mode = Mode}} ->
                    {[{ChildRel, Size, Mode band 8#100 =/= 0} | F], L, S, U};
                {ok, _} ->
                    {F, L, [ChildRel | S], U};
                {error, _} ->
                    {F, L, S, [ChildRel | U]}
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

raise(Kind, Selector, Hint, Details) ->
    E0 = beamtalk_error:new(Kind, 'Ofs'),
    E1 = beamtalk_error:with_selector(E0, Selector),
    E2 = beamtalk_error:with_details(E1, Details),
    beamtalk_error:raise(beamtalk_error:with_hint(E2, Hint)).
