# ofs

Open Factory Specification.

A Beamtalk library that loads, validates and resolves an Open Factory Spec
tree (target: open-factory-spec v0.2.0).

```beamtalk
(FactoryResolver load: "path/to/factory") match: [
  Result ok: factory -> (factory worker: "implementer") settings;
  Result error: errors -> errors collect: [:e | e describe]
]
```

`FactoryResolver load:` does all of it in one call. The steps are also there on
their own, and `ofs` has a command for it.

## The `check` command

```bash
beamtalk run OfsCheck main: /absolute/path/to/factory
```

Run it in a checkout of `ofs`, or from anywhere with
`beamtalk -C path/to/ofs run OfsCheck main: ...`. Give the factory as an
absolute path: with `-C` a relative one is taken from the `ofs` checkout.

It loads, validates and resolves the directory and prints every failure as
`file:path: rule`, or `file: rule` for the file as a whole, each followed by an
indented line that says what is wrong:

```text
factory.yaml:workerDefaults.model: unsupported
    model routers (`router:<alias>/<name>`) come from imports, which are not supported yet
workers/a/worker.md: missing_fence
    line 1: file must start with a "---" frontmatter fence
```

The exit status is 0 for a valid factory, 1 for one with failures and 2 for a
wrong use. The failures are on standard output; `beamtalk`'s build progress is
on standard error.

`ofs` has no network, so for an [import](#importing-skills) it checks the file
under `imports/` but not what is in the repository: whether it can be fetched,
has the skills that are named, and whether those are valid. A `note:` line on
standard error says so for each import and does not change the exit status. The
runtime checks the rest when it loads the factory.

What it checks is described below: that every file parses (Loading), that each
follows the spec's field rules (Validating), and the rules across files, such as
references to workers, runners and stages that exist and exactly one foreman
(Resolving). What the spec allows and `ofs` does not is under
[Rejected for now](#rejected-for-now).

### In a factory repository's CI

After installing Erlang/OTP and Beamtalk:

```yaml
- uses: actions/checkout@v4
- uses: actions/checkout@v4
  with:
    repository: jamesc/beamtalk-ofs
    ref: <commit of ofs to check with>
    path: .ofs
- run: beamtalk -C .ofs run OfsCheck main: "$GITHUB_WORKSPACE"
```

The loader ignores `.ofs`, which holds no resource path of the factory.

## Loading a factory tree

```beamtalk
(FactoryLoader load: "path/to/factory") match: [
  Result ok: tree -> tree ofKind: #worker;
  Result error: errors -> errors collect: [:e | e describe]
]
```

`FactoryLoader load:` walks a directory rooted at `factory.yaml` and returns a
raw `FactoryTree` of `Resource` values (kind, name, relative path, parsed data
and, for Markdown, the body). Nothing is validated beyond "parses". `data` is a
`YamlMapping`, which reads like a Dictionary and keeps the order of the keys.

- Resources are found by path: `workers/<name>/worker.md`,
  `automations/<name>/automation.md`, `runners/<name>.yaml`,
  `webhooks/<name>.yaml`, `scorers/<slug>/scorer.md`, `imports/<alias>.yaml`
  (or `.yml`), overrides of imported components (`workers/@<alias>/<name>/...`),
  `.yaml`/`.yml`/`.md` files under `benchmarks/<suite>/`, and skill folders
  (below). Other files are ignored.
- Only `workers/<name>/worker.md`, `automations/<name>/automation.md` and
  `scorers/<slug>/scorer.md` are resources; deeper files are ignored. Only
  `benchmarks/` may nest.
- Symlinks are never followed. One at or above a resource path (`workers`,
  `workers/a/worker.md`, `factory.yaml`, ...) is a `#symlink` error; links
  elsewhere (`.git`, `node_modules`) are ignored. A directory that cannot be
  listed, a name that is not valid UTF-8 and a FIFO or device at a resource
  path are `#unreadable` errors, and the walk carries on.
- A YAML file or frontmatter holds exactly one mapping document; a second
  document is a `#multiple_documents` error.
- Markdown files need both `---` fences (a fence is a line of exactly `---`;
  a BOM is accepted) (Symphony's loader tolerates a missing
  one; the spec does not). Comment-only frontmatter counts as empty.
- Errors are `LoadError` values with the file, the line where known and a
  kind. All of them are returned, not only the first, up to 200 for each file;
  one `#too_many_errors` error then says there are more.
- YAML is parsed with limits on time and memory that suit small files, so a
  file built to be expensive (nested aliases) is an `#invalid_yaml` error.

### Duplicate mapping keys

Each repeated key is a `#duplicate_key` error with its file line (frontmatter
lines are file lines). Keys are the same when they read as the same value, so
`a` and `"a"` are, and `1` and `"1"` are not. The message prints a key only up
to its first `=`, `:` or space, and at most 80 characters of it, because a slip
in the YAML can put a secret in a key.

The parsing is the [`yaml`](https://github.com/jamesc/beamtalk-yaml) package's.

### Skills

A skill is a folder with a `SKILL.md`: `skills/<name>/` for every worker,
`workers/<worker>/skills/<name>/` for one. Each resolved `Worker` lists the
`skills` it sees, by name, its own winning over a shared one of the same name
([imported skills](#importing-skills) come after both).
A `Skill` has its frontmatter, its body and `files`: every file of the folder
with its bytes and whether it is executable.

- All of it is read at load. A runtime writes a skill from `files`; `folder` is
  for messages, since its files may have changed since.
- No file in a skill folder is left out, `.git` and `.DS_Store` included.
- A symlink, FIFO or device anywhere under a skill folder is an error.
- A folder may hold 5 MB (5,242,880 bytes). `load:options:` with
  `#maxSkillBytes` sets another limit. Sizes are checked before anything is
  read, and the bytes read are checked again.

Where the rules come from:

| Rule | Source |
|---|---|
| Where skills are, and that a worker's own wins a name clash | Open Factory Spec §2 and §4 |
| `name` and `description` are required, with their lengths and characters; `license`, `compatibility`, `metadata` and `allowed-tools` have their types | [Agent Skills](https://agentskills.io/specification), the format the Factory spec names |
| `name` is the folder's name, so a clash is by that name | Agent Skills |
| Frontmatter fields that Agent Skills does not define are kept, not rejected | `ofs`: it does not say |
| The size limit, and no symlinks | `ofs` |

### Importing skills

`imports/<alias>.yaml` takes skills from another repository (Open Factory Spec
§4.1):

```yaml
source: acme/skills@4b825dc642cb6eb9a060e54bf8d69288fbee4904
skills:
  include: [draft-adr, "review-*"]
  exclude: [review-old]
```

`ofs` does not fetch. A runtime asks what a tree needs, fetches it, and hands over
one directory for each import, or the reason why there is none:

```beamtalk
tree := FactoryLoader read: "path/to/factory"
answers := (SkillImports neededBy: tree)
  inject: #{}
  into: [:acc :i |
    acc at: i alias put: (ImportSource root: "path/to/checkouts/{i commit}" skipped: #())
  ]
FactoryResolver resolve: (SkillImports add: answers to: tree)
```

- `source` must name a full commit, 40 lowercase hexadecimal digits. A tag, a
  branch or no ref is an `#unsupported` error: the skills could change without an
  edit in the factory. The mapping form (`owner`, `repo`, `codeForge`, `ref`)
  works too.
- The skills of a repository are the folders `skills/<name>/` with a `SKILL.md`,
  in the directory that `path` gives or else the root. An entry of `include` or
  `exclude` is a name (`draft-adr`) or a path from that directory
  (`skills/draft-adr`), with `*`, `**`, `?` and `[...]` as patterns. An entry that
  matches no skill is an error, in `exclude` too, and so is an import that ends up
  with none.
- An imported skill follows the same rules as the factory's own: valid
  frontmatter, the size limit, no symlinks. Only the skills that are taken are
  checked. In errors and in `Skill folder` its path starts with `@<alias>/`.
- Every worker sees the imported skills. Where names clash, the nearest wins: a
  worker's own skill over one of the factory's `skills/`, and that over an imported
  one. Two imports that bring the same name are an error, since neither is nearer;
  leave it out of one with `exclude`.
- An import whose files the runtime does not have is a `#not_fetched` error, so a
  factory never resolves without the skills it asks for. `FactoryResolver load:`
  gives that error for every import.
- `ImportSource skipped` lists the symlinks and submodules that a runtime did not
  write out. One inside a skill that is taken is an error.
- Two files `imports/<alias>.yaml` and `.yml`, and the aliases `warp` and `team`,
  are errors.

Which skill wins between a worker's own and the factory's is in the spec; that
imports come last, and that two of them must not clash, is a choice of `ofs`.

## Validating the files

```beamtalk
(FactoryLoader load: "path/to/factory") match: [
  Result error: errors -> errors collect: [:e | e describe];
  Result ok: tree -> (FactoryValidator validate: tree) match: [
    Result ok: definition -> definition workers;
    Result error: errors -> errors collect: [:e | e describe]
  ]
]
```

`FactoryValidator validate:` checks every file against the field rules of the
spec's JSON Schemas and returns a `FactoryDefinition` of typed values
(`FactorySpec`, `WorkerSpec`, `RunnerSpec`, ...). The decoding is written by
hand; `ofs` has no JSON Schema engine.

- Errors are `ValidationError` values: the file, the field within it (e.g.
  `triggers[0].schedule.cron`), the rule broken and a message. All of them are
  returned. Messages never repeat the value, which may be a secret. The field
  path shows mapping keys, but a key is cut at its first `=` or `:` and a list
  or mapping used as a key shows as `[<list>]` or `[<mapping>]`, in `env` and
  `headers` a key is also cut at its first space, and no key shows more than 80
  characters, because a slip
  such as `env: {TOKEN=abc}` puts the value in the key.
- `harness.type` and a trigger's `provider` and `event` may be any non-empty
  string. Whether one is supported is for the runtime to say.
- `x-` extension fields are allowed. They are not in the typed values; read them
  from the `Resource`. The one exception is [`x-willow`](#x-willow).
- Under `benchmarks/<suite>/`, only `suite.yaml` and `tasks/<task>.yaml` are
  valid. Any other file the loader finds there is an `#unknown_file` error.
- Rules in the prose of the spec but not in its schemas are checked by
  `FactoryResolver`, below.
- A stage's gates come out in the order of the file, which is the order they run
  in. Stages come out ordered by name.

### `x-willow`

The spec lets a runtime add fields of its own if their names start with `x-`, and other
runtimes ignore those. `x-willow` holds what Willow,
[beamtalk-willow](https://github.com/jamesc/beamtalk-willow), adds. Its old name `x-beamtalk` still works and
means the same, but both at one place are an error. `ofs` checks it like any
other field: an unknown key in it is an `#unknown_field` error, and so is the field itself at a
place that has nothing to say there. It is for the stages of a blueprint, their gates and the ways in
their `to`, for `factory.yaml` and for workers.

**Two forms of a stage.** What a stage ends with stands [on its ways](#results-on-the-ways) or, in the older
form, in a table `result: verdicts:`. Both work and give the same values. A stage that uses keys of both is an error;
the stages of one factory can differ.

| Older key | Newer key |
|---|---|
| `result: verdicts:` on the stage | `result` on each way in `to` |
| `after` | `onlyAfter`, also with a list |
| a verdict `gate:<name>` | nothing to write: each gate with `when` is one |
| `gives`, `ask` | `checkAs`, `foremanAlsoChecks` on the stage |
| `checks` of a verdict | `exitChecks` of the stage |
| `pullRequest: green` | `waitFor: [pipeline, review, no-conflict]` |
| `whenMerged` | `asSoonAs: merged` on the way |
| `answers` | `buttons` |
| `issue` of a stage of its own | `updateIssue` on the way |

#### Results on the ways

```yaml
stages:
  verify:
    worker: reviewer
    prompt: Look for mistakes.
    gates:
      unsure:
        when: Nobody but the owner can say whether it is a mistake.
        prompt: Is this meant so?
        outputs: Yes, or what is wrong.
        x-willow:
          buttons: ["Yes, it is."]
    x-willow:
      checkAs: findings                       # task, plan, commits, findings or text
      foremanAlsoChecks: Is each finding real?
      entryChecks: [just build]               # a command; the same as `run: just build`
      exitChecks:
        - {run: just lint, timeout: 5m}
        - waitFor: [pipeline, review, no-conflict]    # or some of them
          otherwise: needs-changes            # a stage or a `result` in the stage's `to`; may be left out
          timeout: 72h                        # at most 720h; may be left out
          updateBranch: just build            # needs `otherwise`; may be left out
    to:
      - stage: ship
        when: There is no mistake.
        x-willow: {result: good}
      - stage: build
        when: There is a mistake.
        x-willow: {result: needs-changes, returnsFindings: true}
      - stage: end
        when: The owner drops it.
        x-willow: {result: dropped, onlyAfter: unsure}
      - stage: end
        when: The pull request is merged.
        x-willow: {asSoonAs: merged}
```

- `result` is the name by which an agent chooses the way. If one way of a stage has it, each needs it, apart from those with
  `asSoonAs`, one that only `otherwise` leads to, and [one of a stage with stages](#the-way-out-of-a-stage-inside). `Stage result` then is a `StageResult`. Its verdicts are the ways in the
  order of the file, and after them the gates with `when`: asking there is also a way to end the work. Each name is there once,
  apart from [ways with a condition](#conditions-and-skipped-stages),
  and `stuck` is always possible, so no way can have it.
- `onlyAfter` names a gate or several. The way is closed until a person has answered at one of them. `StageVerdict onlyAfter` has them all,
  `after` the first.
- `asSoonAs` is for a way that the runtime takes by itself: `merged`, or `main-pipeline` once the pipeline of the default
  branch has passed. `Stage asSoonAs` has it, for example as `#{"merged" => "end"}`. For `merged`, `whenMerged` of the stage's
  gates and of its check of the pull request has it too.
- `updateIssue` says what the runtime changes on the task's issue when the way is taken: `status-and-labels`,
  `close-as-duplicate`, which needs `onlyAfter`, or `add-comment`. `StageVerdict updateIssue` has it.
- `startTask` is the text of a new task that the runtime starts when the way is taken. `StageVerdict startTask` has it.
- `checkAs` says what the runtime looks at before a result counts. With `findings` one way has `returnsFindings: true`, for
  mistakes that have to be fixed, and another one doesn't.
- `exitChecks` hold for each result without `onlyAfter`, and stand in the `checks` and `pullRequestCheck` of its verdict. If no
  way has a `result`, `Stage exitChecks` and `Stage pullRequestCheck` have them. `PullRequestCheck waitFor` has the conditions.
- `updateBranch` lets the runtime merge the target branch into the branch of the pull request itself, if that has no conflict.
  It is the command that has to pass after that, written as in `exitChecks`. `PullRequestCheck updateBranch` has it as an
  `ExitCheck`, or nil.
- `waitFor` can also have `host-approvals`, those that the code host wants before a merge, and `host-rules`, whatever else it wants.
  A stage can have several entries with `waitFor` after its commands, each with its own `otherwise` and `timeout`. They count in the
  order of the file. `PullRequestCheck steps` has one for each, and the check itself the conditions of all,
  with the first `otherwise` and `updateBranch` that there is.
- `from` next to `waitFor: review` names who has to have reviewed: a login, or a list of them, such as `from: [GitLabDuo]`. A bot on
  GitHub is written with `[bot]`. `PullRequestCheck reviewers` has them, and is empty if the file names nobody. What counts as a
  review is up to the runtime.
- `draft: true` on a stage says that the pull request which it opens is a draft until the runtime marks it ready. `Stage isDraft` has it.
- A stage with stages takes over the result of its last one. Its ways name those that can leave it, and it has no `checkAs`,
  `foremanAlsoChecks` or `answersPoints`. If its ways have results, its `exitChecks` can only wait for the pull request, with `waitFor`:
  a way to the stage in `otherwise` starts here and not at a stage inside. Commands stand at the stages inside.
- `otherwise` names a stage in `to`, or the `result` of a single way there without `onlyAfter`. If a stage has that name, it counts.
  With a result, `otherwise` of the check is where that way leads, which can be `end`, and `otherwiseResult` has the result.
- `answersPoints: true` beside `checkAs: findings` says that the agent answers each point of the task: whether it is met, and how that
  shows. `Stage answersPoints` has it. What the points are, and what an answer has to have, is up to the runtime.
- `sameIntent: false` beside `checkAs: task`, `plan` or `findings` says that the runtime doesn't compare the result with what the task
  asks for, and `true` that it does. `Stage sameIntent` has it, or nil if the file doesn't say. What holds then is up to the runtime.

#### The way out of a stage inside

```yaml
verify:
  worker: reviewer
  start: {to: review}
  stages:
    review:
      # ...
      x-willow:
        checkAs: findings
        exitChecks:
          - {waitFor: pipeline, otherwise: needs-changes}
      to:
        - {stage: merge, when: There is no mistake., x-willow: {result: clean}}
        - {stage: end, when: There is one., x-willow: {result: needs-changes, returnsFindings: true}}
    merge:
      # ...
      to:
        - {stage: end, when: It is merged., x-willow: {result: merged}}
  to:
    - {stage: build, when: There is a mistake., x-willow: {result: needs-changes}}
    - {stage: ship, when: It is merged.}
```

- An `otherwise` that names a result takes the work out of `verify` in the same way as the agent of `review` does.
- One way of a stage with stages can have no `result`. It is for each result that no other way names, and for a stage inside that
  ends without one. In the `StageResult` it is the verdict whose name is empty. A second one is an error, and so is one that nothing
  can lead to.
- A result that sends work back needs a way of its own: one with `returnsFindings`, and one that an `otherwise` names.
- A stage in which the runtime only waits can have such a way too. Its other way, for when all is right, has no `result` then, and
  `Stage result` is nil.

#### Conditions and skipped stages

```yaml
to:
  - stage: build
    when: It is a small fix.
    x-willow:
      result: small
      onlyIf: {label: S, files: 5, lines: 100}    # all that is there has to hold
      skips: plan
  - stage: plan
    when: It is a small fix, but not one that may go without a plan.
    x-willow: {result: small}
```

- `onlyIf` is what the runtime itself has to see before the way is open: `label`, one that the task's issue has; `changes`, patterns
  for paths, of which a file of the change has to fit one; `files` and `lines`, how large the change may be at most. When it looks at each is up
  to the runtime. `onlyIf` can't stand beside `onlyAfter` or `returnsFindings`.
- Several ways can have the same `result` then. The runtime takes the first whose `onlyIf` holds, and the last has none. They have the
  same `updateIssue`, and at least one of them has `skips`. They are one `StageVerdict`: the last way, with the others in `conditional`. So a runtime that
  doesn't know `conditional` takes the way that is always open.
- `skips` names the stage beside this one that the way leaves out. It can also stand on a way without `onlyIf`, which an agent chooses.

#### One session for several stages

`session: <word>` on stages says that those with the same word are one conversation, also when a stage is entered again. The spec only has
that for stages inside another one with the same worker. What an agent may do still goes by the worker of the present stage. `Stage session` has the word, or nil.

- It is for a stage whose worker isn't that of the scope around it. If the stage has stages, those of its own worker are in the session.
- All workers of one session have the same harness.
- A stage with `checkAs: findings` can't have one, nor can one inside a stage with the same word.

#### The status of the issue

```yaml
stages:
  plan:
    # as usual, and:
    x-willow: {status: Planning}
  build:
    # as usual, and:
    x-willow: {status: In progress}
```

`status` on a stage says which status the issue of the task has while the stage runs, by its name in the issue tracker. `Stage status` has it, or nil.

- A stage without it has nil, also inside a stage that has one. For a runtime the one of the stage around it counts then.
- It can stand in both forms of a stage, with stages or without.
- Which statuses there are, and what happens if somebody else changes it, is up to the runtime. **An `ofs` from before it refuses it** as an unknown field.

#### What runs which tests

```yaml
# at the top of factory.yaml
x-willow:
  tests:
    - {files: ["test/**"], run: just test}    # the command of a check in the blueprint
    - {files: ["e2e/**"], job: e2e}           # a job in the pipeline of the pull request
```

`Factory tests` has a `TestRun` for each. With it a runtime can say which tests a change touched and nothing ran. That the command and the job
exist is for the runtime to check. The patterns are those of `changes` in `onlyIf`.

**Approvals.** A stage, or one of its gates, can say how many different people have to say yes before the task goes on:

```yaml
stages:
  plan:
    # as usual, and:
    x-willow:
      approvals: 1              # the runtime asks with words of its own
  verify:
    # as usual, with a way that has `asSoonAs: merged`, and:
    gates:
      merge:
        prompt: Merge the pull request, or say what has to change.
        outputs: That it was dropped, or what has to change.
        x-willow:
          approvals: 1          # the same with words, buttons or ways of your own
          yesIs: merged         # only the merge counts as the yes; may be left out
```

`Stage approvals` and `GateSpec approvals` have the number, or nil, and `GateSpec yesIs` is `merged` or nil. A stage has one
approval at most. It is always asked, so its gate has no `when`, and it isn't among the verdicts. With `yesIs: merged` the
number has to be 1, as the host of the pull request counts its own approvals. For a gate that has neither `when` nor
`approvals`, `approvals` is nil, although it is always asked too. **A runtime that doesn't know the field goes on without
the approval of a stage.** It does ask at a gate.

**The issue and the commits.** Two entries of `exitChecks` are no commands. The runtime makes these checks itself:

```yaml
x-willow:
  exitChecks:
    - issue:                      # at least one of the three
        labels: [type, size]      # exactly one label for each name
        priority: set
        assignee: set
    - commits: issue-number       # or `conventional`, or both in a list
```

With `conventional`, `types: [feat, fix]` and `scopes: [parser]` beside `commits` say which ones are allowed. Each of
the two checks can stand once in a list, among the commands and before a `waitFor`. `Stage exitChecks`, or `checks` of a
verdict, has them as `ExitCheck` values in the order of the file, with `isCommand` false and an `IssueCheck` in `issue`
or a `CommitsCheck` in `commits`. Which labels a name stands for, and how a title has to look, is up to the runtime.
`entryChecks` and the older form of a result can't have them. **An `ofs` from before these refuses them** as unknown
fields.

**After the merge** a stage can wait for the pipeline of the default branch:

```yaml
x-willow:
  exitChecks:
    - waitFor: main-pipeline
      otherwise: main-is-red    # a stage or a `result` in the stage's `to`; may be left out
      timeout: 12h              # at most 720h; may be left out
```

`Stage mainPipelineCheck` has it as a `MainPipelineCheck`, or nil, also if the stage's ways have results. It is the last of the
`exitChecks` and can't be combined with a wait for the pull request.

#### The older form, and what both have

**Exit checks** of a stage:

```yaml
stages:
  build:
    x-willow:
      exitChecks:
        - name: Changed parts    # what people read in place of the command; may be left out
          run: just ci-changed
          in: beamtalk    # the name of a repository in factory.yaml; may be left out
          timeout: 60m    # 90s, 60m or 2h, at most 24h; may be left out
```

`Stage exitChecks` has them as `ExitCheck` values, in the order of the file. They are commands
that have to pass before the stage's gates and edges come. Without `in` it is for the runtime to say
where one runs; beamtalk-willow refuses that if a task has several repositories, which also depends
on the workers' `requiredRepos`. No shell runs them, so `run` is plain
words with one space between them. Whether a command may run is not for `ofs` to say, nor for
the definition: beamtalk-willow asks the operator's permissions. **A runtime that doesn't know
the field leaves the stage without the check.**

A `name` is one line of plain text of at most 60 characters. An entry of `entryChecks`, the command in `updateBranch` and those of a
verdict can have one too. Two checks of a stage can't have the same one, unless they are the same command in the same repository, before
the work and after it. `ExitCheck name` has it, or nil. **An `ofs` from before it refuses it** as an unknown field.

The last entry of `exitChecks` can wait for the pull request of the task instead:

```yaml
stages:
  verify:
    to:
      - {stage: build, when: Something has to be mended.}
      - {stage: ship, when: Nothing has.}
    x-willow:
      exitChecks:
        - pullRequest: green
          otherwise: build    # where to go if it isn't, one of the stage's `to`; may be left out
          timeout: 48h        # how long to wait, at most 720h; may be left out
```

`Stage pullRequestCheck` has it as a `PullRequestCheck`, or nil. What green means, and which host has the
pull request, is up to the runtime.

**Entry checks** of a stage are commands that have to pass before any work of the stage begins:

```yaml
stages:
  build:
    x-willow:
      entryChecks:
        - run: just build
          in: beamtalk    # `in` and `timeout` as in `exitChecks`
          timeout: 60m
```

`Stage entryChecks` has them as `ExitCheck` values, in the order of the file. `pullRequest` can't be among
them. They are for code that no worker has changed yet, so that a fault of the machine or of the branch
shows before anybody works; that they run only then is up to the runtime. **An `ofs` from before the field
refuses it** as an unknown one, and another runtime leaves the stage without the check.

**Answers** of a gate (`buttons` in the newer form), where its author knows which there are:

```yaml
gates:
  scope:
    prompt: Shall an empty export give a file?
    outputs: which of the two, and why
    x-willow:
      answers: [A file with the headings, No file]
```

`GateSpec answers` has them in the order of the file. A runtime can offer them as buttons
that send just this text. They don't limit what a person may answer, and **a runtime that
doesn't know the field only shows no buttons.** Each is one line of at most 80 characters. YAML
reads some words as other values than text, such as `true`, so put those in quotes. An
answer with a comma in it needs quotes too, or it is read as two answers.

A gate can also lead on by itself **once the pull request of the task is merged:**

```yaml
stages:
  ship:
    to:
      - {stage: build, when: Something has to change.}
      - {stage: end, when: It was merged or dropped.}
    gates:
      merge:
        prompt: Merge the pull request, or say what has to change.
        outputs: That it was merged or dropped, or what has to change.
        x-willow:
          whenMerged: end    # one of the stage's `to`
```

`GateSpec whenMerged` has it, or nil. The question stays open meanwhile, and a person can answer it as any
other. **A runtime that doesn't know the field waits for that answer.**

**What is written to an issue.** A stage can write to the issue that its task is about, in an issue tracker:

```yaml
    record:
      # as usual, and:
      x-willow:
        issue:
          proposal: look         # the stage whose output proposes what to change
          duplicate: duplicate   # a gate of that stage; only a yes there closes a duplicate. May be left out
    note:
      # as usual, and:
      x-willow:
        issue:
          plan: plan             # the stage whose output becomes a comment
```

`Stage issueWrite` has it as an `IssueWrite`, or nil. It has either `proposal` or `plan`, and each names another
stage of the blueprint that has a `prompt`. Whether that has run by then isn't checked here. The tracker, the form of a proposal, and what may be changed are up to the runtime.

**The result of a stage, in the older form.** Instead of `exitChecks`, a stage can say in which form it ends: with one verdict of a list, each with
where it leads and what has to pass before it counts:

```yaml
    verify:
      # as usual, with `gates` and `to`, and:
      x-willow:
        result:
          gives: findings               # or task, plan, commits: what the stage hands over besides
          ask: Is each finding real?    # one more question for whoever checks the result
          verdicts:
            clean:
              to: stage:ship            # or gate:<name>, or end
              when: Nothing has to be mended.
              checks:                   # as `exitChecks`; one for the pull request can say where a merge leads
                - {pullRequest: green, otherwise: build, whenMerged: end, timeout: 72h}
            mend: stage:build           # the short form; `when` is then that of the way or the gate
    plan:
      # as usual, with a gate `decide`, and:
      x-willow:
        result:
          gives: plan
          verdicts:
            ready: stage:build
            undecided: gate:decide
            dropped: {to: end, after: decide}   # only an answer at the gate `decide` can lead here
```

`Stage result` has it as a `StageResult`, or nil, and its `verdicts` are `StageVerdict` values in the order of the file.

- Each way and each gate of the stage needs something that leads to it, and each verdict a way or a gate that is there.
- A stage with stages takes over the verdict of its last one. So it lists those that can leave it, without `gives`, `ask` or `checks`.
  If it has gates of its own, it can also have verdicts with `after`.
- Without `gives` it is a stage that the runtime does itself, and has no checks.
- With `findings` the verdicts are `clean` and `mend`, and besides them only those with `after`.
- `stuck` is a verdict that every stage has, so none can list it.

What the fields of a result are, and who checks it, is up to the runtime.

**Agent plugins.** `factory.yaml` says which there are, and a worker which it has:

```yaml
# factory.yaml
x-willow:
  plugins:
    dev-workflow: acme/plugins@4b825dc642cb6eb9a060e54bf8d69288fbee4904
    review:
      source: gitlab.example.com:acme/tools@4b825dc642cb6eb9a060e54bf8d69288fbee4904
      path: plugins/review    # where the plugin is in the repository; may be left out for its root
      skills: [read-diff]     # which of its skills to take; may be left out for all
```

```yaml
# workers/<name>/worker.md
x-willow:
  plugins: [dev-workflow]
```

`Worker plugins` has them as `PluginSpec` values, in the worker's order. As for
[imports](#importing-skills), a source has to name a full commit. A worker that names a plugin
which isn't declared is an error. What is in the repository is not looked at here:
`PluginSpec neededBy:` tells a runtime what to fetch, and the rest is up to it. **A runtime that
doesn't know the field gives the worker no plugins.**

**A limit of tokens.** `factory.yaml` can say how many tokens a task may use at most, as a whole number:

```yaml
x-willow:
  tokens: 3000000
```

`Factory tokens` has it; it is `nil` if the field is left out. What counts, and what happens at the limit, is up to
the runtime. It should only ever lower a limit that its operator has set.

**Issues that are ready.** `factory.yaml` can say what an open issue has to have so that the runtime offers it as
one that can be started:

```yaml
x-willow:
  ready:
    label: ready          # or `status`, or both: then it needs the two of them
    status: Todo
```

`Factory ready` has it as a `ReadyRule`; it is `nil` if the field is left out. Both are names as the issue tracker has
them, and `ofs` can't say whether there are such. It starts nothing: a trigger with `issue_labeled` does that.

**The labels of the issue.** `factory.yaml` can describe groups of labels, from each of which an agent picks one:

```yaml
x-willow:
  issue:
    labels:
      type:
        oneOf: [bug, feature, chore]
        about: What kind of change it is. A bug is something that worked before.
      size:
        prefix: "size::"        # or `group`: a group in the issue tracker; without any of the three it is the group `size`
        about: S is done in an hour, L takes days.
        required: true          # the issue has to have one
```

`Factory issueLabels` has them as `LabelGroup` values in the order of the file. Upper and lower case of the names don't
matter, and `status`, `priority` and `assignee` can't be one. With such groups, `labels` of a check `issue` in `exitChecks`
can name only these. They need a `blueprint`. Who picks the labels, and which it may set, is up to the runtime. **An `ofs` from before this refuses
it** as an unknown field.

**A to-do list.** A worker can say that its agent should keep one, so that people see how far it is:

```yaml
# workers/<name>/worker.md
x-willow:
  toDoList: true
```

`Worker toDoList` has it; it is `false` if the field is left out. How the agent is asked is up to
the runtime. **A runtime that doesn't know the field doesn't ask.**

**What a worker needs of the machine.** Commands that succeed on a machine that has all of it:

```yaml
# workers/<name>/worker.md
x-willow:
  needs:
    - run: python3 -m pip show PyYAML
      fix: python3 -m pip install PyYAML    # what a person can enter if it fails; may be left out
    - run: just check-tools
```

`Worker needs` has them as `MachineNeed` values. `run` is a command as in `exitChecks`: plain words, and no
shell reads it. `fix` is one line of at most 200 characters, for a person to read; nothing runs it. When the
commands run, in which directory, and whether they may at all, is up to the runtime. **A runtime that doesn't know
the field doesn't look.**

### Rejected for now

These are valid in the spec but are `#unsupported` errors here:

| Feature | Accepted |
|---|---|
| `networkPolicy` | null |
| `hooks` | an empty list |
| macOS and Windows runners | |
| `extends`, anywhere | |
| in `imports/<alias>.yaml`: a `source` without a full commit, `bundles`, and every kind but `skills` | [skills of a pinned commit](#importing-skills) |
| overrides of imported components, `<dir>/@<alias>/<name>` | |
| `<alias>/<name>` and `warp/...` references to workers and runners | |
| model routers, `model: router:<alias>/<name>` | |

`ofs` rejects them because it cannot yet carry them out: it can take only skills
from another repository, it cannot run hooks, it has no network policy to apply,
and it knows Linux runners only. Accepting one silently would let a factory seem
to be set up in a way it is not.

What sits inside a rejected `hooks`, `networkPolicy` or `extends`, and the fields
that customise an extended blueprint or worker (`params`, `staffing`, ...), is
not checked further.

## Resolving the factory

`FactoryResolver resolve:` takes a loaded tree. `FactoryResolver load:` takes a
directory. Both check every file as above, then the rules across files, and
return one `Factory`: typed, immutable data with no blocks in it.

- Every problem in the tree comes back in one list: `LoadError` for a file that
  does not parse, `ValidationError` for a broken rule. Both have `path`, `field`,
  `rule` and `describe`.
- A file that fails on its own does not hide errors in other files, and causes
  none there. If `runners/linux.yaml` does not parse, the workers that use
  `linux` are not told that it does not exist.
- Every worker, automation and scorer has its effective `settings`. An automation
  also has the `worker` that runs it, and that worker's `requiredRepos` before its
  own.
- `factory.yaml` lists a repository once. Where `codeForges` has exactly one entry,
  a repository without `codeForge` is on that one. A `requiredRepos` entry without
  `codeForge` is an error when several repositories have its owner and name.
- Every blueprint stage has `run`: `#inline` when its worker is the worker of its
  scope, else `#child`. `prompt` is the text, also when the blueprint names a file.
  `Factory scopeOf:` gives the scope that directly holds a stage.
- `Factory secrets` and `Factory mcpServers` are those at the top of
  `factory.yaml`. The spec does not say that workers inherit them, so they are not
  merged into any worker's settings.

### The settings cascade

`workerDefaults` → worker → automation, and `scorerDefaults` → scorer. Scorers
inherit nothing from `workerDefaults`. An automation that targets a `stage` runs
with the settings of the stage's worker.

| Field | Omitted | `null` | Set |
|---|---|---|---|
| `model` | inherits | inherits | replaces the inherited `model` or `harness` |
| `harness` | inherits | not allowed | replaces an inherited `model`; merges with an inherited `harness` by field |
| `harness.type` | inherits | inherits | replaces; a different type drops the rest of the inherited harness |
| `harness.model` | inherits | inherits | replaces; `""` means the harness's own default |
| `harness.reasoningLevel` | inherits | clears | replaces; `""` clears |
| `harness.auth` | inherits | clears | replaces |
| `runner` | inherits | inherits | replaces |
| `secrets` | inherits | not allowed | replaces; `[]` clears |
| `mcpServers` | inherits | not allowed | replaces; `{}` clears |
| `requiredRepos` | the worker's | not allowed | an automation's are added to its worker's |

`null` is not allowed for `model` in a scorer, in `scorerDefaults` or in
`workerDefaults`. Outside the cascade, a null `workerRole` means `custom`, and a
null `networkPolicy`, `description` or `displayName` means the same as leaving it
out.

A worker needs a `model` or a `harness` from some level. A `harness` with no
`type` needs one to inherit: over an inherited `model` it is a `#required` error,
because it would replace the model without saying what to run. The spec has no
such rule; this is a restriction of `ofs`.

### Checked against the spec's schemas

`test/fixtures/spec` holds the spec's official schemas and three tables of the
errors `ofs` should report: `verdicts.tsv` for the files of some sample trees,
`rules.tsv` for small files that each break one rule, and `trees.tsv` for small
trees that each break one rule across files. `just test` holds `ofs` to all of
them, and `just cross-check` holds
[`check-jsonschema`](https://check-jsonschema.readthedocs.io) to them. CI runs
both. Each file in `trees.tsv` is valid by its schema, apart from those marked.
Elsewhere the schemas must reject a file exactly when `ofs` reports an error, with
two exceptions: a feature rejected for now, and a mapping key that is not a
string (`env: {8080: x}`), which JSON cannot express and `ofs` wants in quotes.

`test/fixtures/verdicts` holds `check` to its lines for whole trees: each
`yaml` and `markdown` example of the spec (in `test/fixtures/spec/docs-source`,
in trees with the workers and runners the examples name but do not show), every
feature rejected for now, and broken trees.

## Building

```bash
just build
```

The classes in `src` are in folders: `loading`, `spec` (what the files say), `checks`, `skills` (with imports),
`willow` (what `x-willow` adds) and `resolved` (the parts of a `Factory`). A folder is part of the name of a compiled
module, as in `bt@ofs@spec@worker_spec`, but not of the class. So when a class moves to another folder, a program that
uses `ofs` has to be built anew. Its source stays as it is.

## Testing

```bash
just test
```

## License

Apache-2.0 -- Copyright 2026 James Casey

The schemas and examples from the Open Factory Spec in `test/fixtures/spec` are
under its MIT License; see `test/fixtures/spec/README.md`.
