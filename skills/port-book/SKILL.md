---
name: port-book
description: Reserve a local port before running any server, so two projects never collide. Use whenever you are about to bind, expose, or hardcode a port — a dev server, API, preview, docker -p mapping, test fixture, or anything that calls .bind()/listen()/--port. Also use when a port is already in use, when you need to know what a port belongs to, or when releasing one. Triggers - "port-book", "which port", "port already in use", "start a dev server", "pick a port", "reserve a port", "free the port".
---

# port-book

A ledger of which local port belongs to which project. Run it **before** you choose a
port, not after something breaks.

## The one rule

**Never invent a port number.** Ask for one:

```bash
PORT=$(port-book get <project> [service])
```

`get` prints only the number, so it composes directly into whatever you are launching.
It is idempotent — the same project+service always gets the same port back, so it is
safe to call on every run, and safe to bake into a start script.

```bash
PORT=$(port-book get my-api) && python -m http.server "$PORT"
```

## When the port is not yours to choose

Some things demand a fixed port — a value already in a config file, a docker-compose
mapping, a webhook URL someone else has, port 3000 because the framework says so.
Register it so the ledger stays true:

```bash
port-book set 3000 my-frontend web
```

This is the step that gets skipped, and skipping it is what makes the registry lie.
A port that is used but unbooked will be handed to someone else.

## Full command set

| Command | Does |
|---|---|
| `port-book get <project> [service]` | Assign (or return) a port. Prints the number only. |
| `port-book set <port> <project> [service]` | Register a specific port. Refuses to steal another project's. |
| `port-book check <port>` | Who owns it. Exit 0 if booked, 1 if free. |
| `port-book free <port>` | Release it. |
| `port-book list` | Everything booked. |

## What this does NOT tell you

`port-book` records what is **claimed**. It does not look at your network stack.

- A booked port with nothing running on it is still reserved — that is the point.
- An unbooked port may well have something listening on it right now.

To see what is actually **listening**, use `lsof -nP -iTCP:<port> -sTCP:LISTEN`
(or `ss -ltnp` on Linux). Reach for that when diagnosing "address already in use";
reach for `port-book` when deciding what number to use in the first place.

## Honest note on enforcement

A skill file is a prompt, and a prompt competes with everything else in context at the
moment you pick a number. In a live test, an agent that had this exact rule available
still hardcoded a made-up port and consulted nothing — while obeying a different rule
in the same context that had a tool-call hook behind it.

If you want this actually followed rather than merely documented, install the
PreToolUse hook shipped in `hooks/` of the port-book repo. It fires on bind syntax
and is the only thing guaranteed to be present at the moment the decision is made.
Keep the skill too — the hook says *no*, the skill explains *what to do instead*.
