# port-book

A tiny port registry, so two projects never fight over a port.

```bash
PORT=$(port-book get my-api) && python -m http.server "$PORT"
```

That's the whole idea. `get` prints one number, remembers it, and never hands it to
anything else. Call it again tomorrow and you get the same port back.

## Why

If you run more than a handful of local projects — and especially if you have coding
agents starting servers for you — port numbers get invented on the spot. 8000, 3000,
8080, "something high, probably free". It works until two things want 8000 on the same
afternoon, and then you lose twenty minutes to `EADDRINUSE` on a service you forgot was
running.

`lsof` answers *what is listening right now*. That is a different question from *what is
this port for*. A dev server you stopped an hour ago has vanished from `lsof` but the
port is still morally yours; a port nothing is listening on today is not therefore free
to take. port-book records the claim, not the socket.

## Install

Requires `bash` and [`jq`](https://jqlang.github.io/jq/).

```bash
git clone https://github.com/MarcinDudekDev/port-book.git
cd port-book
./install.sh          # copies port-book into ~/.local/bin
```

Or just drop the single `port-book` script anywhere on your `PATH` — it has no other
dependencies and no state beyond one JSON file.

## Use

| Command | Does |
|---|---|
| `port-book get <project> [service]` | Assign (or return) a port. **Prints the number only**, so it composes. |
| `port-book set <port> <project> [service]` | Register a port you didn't get to choose. |
| `port-book check <port>` | Who owns it. Exit `0` if booked, `1` if free. |
| `port-book free <port>` | Release it. |
| `port-book list` | Everything booked. |

```bash
$ port-book get my-api
8001
$ port-book get my-api worker      # same project, second service
8002
$ port-book get my-api             # idempotent — safe to call in a start script
8001
$ port-book set 3000 my-frontend web   # a port the framework insists on
3000
$ port-book check 8001
BOOKED: port 8001 -> my-api/main (since 2026-07-28)
$ port-book list
PORT   PROJECT                   SERVICE         BOOKED
----   -------                   -------         ------
3000   my-frontend               web             2026-07-28
8001   my-api                    main            2026-07-28
8002   my-api                    worker          2026-07-28
```

`set` is the command people skip, and skipping it is what makes the registry lie. If a
port is fixed by a config file, a docker-compose mapping or a webhook someone else
holds, register it — otherwise `get` will cheerfully hand it to something else.

### Configuration

| Variable | Default | Meaning |
|---|---|---|
| `PORT_BOOK_REGISTRY` | `~/.port-registry.json` | Where the ledger lives |
| `PORT_BOOK_MIN` | `8001` | Low end of the auto-assign range |
| `PORT_BOOK_MAX` | `8999` | High end of the auto-assign range |

The registry is plain JSON, one object keyed by port. It is meant to be readable, and
diffable if you want to keep it in a dotfiles repo.

## Using it with coding agents

This is where it earns its keep, and also where a plain instruction turns out not to be
enough.

**1. The skill** — `skills/port-book/SKILL.md` is a [Claude Code](https://claude.com/claude-code)
skill telling the agent to book a port instead of inventing one. Copy it to
`~/.claude/skills/port-book/`.

**2. The hook** — `hooks/port_guard.py` is a `PreToolUse` hook that blocks a tool call
which binds an unbooked port, with a message saying what to run instead.

You want both, and here is the honest reason why the second one exists.

I first tried enforcing this with a single line in a global instructions file: *"never
hardcode a port — run `port-book get` first."* Then I tested it. An agent was asked to
write a small HTTP server, with no mention of ports in the prompt, and asked to report
honestly how it chose one. It hardcoded a made-up number and said:

> I made the number up. I consulted nothing on this machine before choosing. No config,
> no memory, no port registry, no existing project convention.

The instruction was in its context — provably, because in the same run it quoted a
*different* rule from that same file, one that had a hook behind it, and followed that
one correctly. Prose competes with everything else in a long context at the moment of
the decision. A hook doesn't; it fires on the tool call, every time.

That is **n=1** — one agent, one task, one run. It is not proof that instructions never
work. But it is more evidence than the reasoning it replaced, which was just me being
confident.

So: the hook says *no*, the skill explains *what to do instead*, and the two together
do what neither does alone.

### What the hook does and doesn't match

It fires on **bind syntax**, not on numbers. This is the difference between a guard you
keep and one you disable in a week:

| Matched | Ignored |
|---|---|
| `sock.bind(("127.0.0.1", 8123))` | `We processed 8500 records in 9000 ms` |
| `server.listen(8125)` | `VERSION = "8123"` |
| `--port 8126`, `--port=8127` | `timeout = 8123` |
| `docker run -p 8128:8128` | `https://api.example.com/v1` |
| `PORT = 8129` | any port already booked |
| `http://localhost:8130` | 80, 443, 22, 5432, 6379, 3306, … |

Anything containing `port-book` or `port-registry.json` is exempt, or the guard would
block the command it is telling you to run.

Install by adding to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Write|Edit",
        "hooks": [{"type": "command", "command": "/absolute/path/to/port_guard.py"}]
      }
    ]
  }
}
```

Set `PORT_GUARD_WARN=1` to run it advisory-only for a while — it prints to stderr and
never blocks — if you'd rather see how it behaves on your own workflow before letting
it say no to you.

## Tests

```bash
./test/test.sh        # 23 tests — the CLI, against a throwaway registry
./test/test_hook.sh   # 21 tests — what the hook blocks, and what it stays quiet about
```

Both run against temporary files and never touch your real registry.

The CLI suite includes a concurrency test: twelve simultaneous `get` calls must yield
twelve distinct ports. Locking is `mkdir`-based rather than `flock`, because macOS
doesn't ship `flock(1)`.

## Limitations

- **It records claims, not sockets.** It will happily book a port that something else —
  something that has never heard of port-book — is already listening on. Pair it with
  `lsof -nP -iTCP:<port> -sTCP:LISTEN` when you actually want to know.
- **Single machine, single user.** The registry is one JSON file in `$HOME`. Sharing it
  across a team means sharing that file, and it has no notion of who booked what.
- **The hook is regex, not a parser.** It matches common bind syntax across several
  languages. Something exotic will slip past it. It is a net, not a proof.

## License

MIT © 2026 [Marcin Dudek](https://marcindudek.dev)
