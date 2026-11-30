# Architecture

This guide describes how Geocoder is put together: which processes run, what
happens during a call, and where you can plug in your own code.

## Processes

Geocoder has no application of its own. Nothing runs until you add
`Geocoder.Supervisor` to your supervision tree. It starts two children:

```
Geocoder.Supervisor  (one_for_one, registered as Geocoder.Supervisor)
├── Poolboy pool     (registered as :geocoder_workers)
│   ├── Geocoder.Worker
│   ├── Geocoder.Worker
│   ├── Geocoder.Worker      4 workers, up to 2 more under load
│   └── Geocoder.Worker
└── Geocoder.Store   (registered as :geocoder_store)
```

* **The pool** is a [Poolboy](https://hex.pm/packages/poolboy) pool of
  `Geocoder.Worker` processes. A worker holds no state other than the
  configuration it was started with. The pool limits how many requests go to the
  provider at the same time.
* **The store** is a single `GenServer` that caches results in memory.

Every name above is configurable (see `Geocoder.Config`), which is what makes it
possible to run [several pools](multiple-pools.md).

## What happens during a call

```
your process                 worker process               store process
────────────                 ──────────────               ─────────────
Geocoder.call("Toronto")
  │
  ├─ check a worker out of the pool
  ├─ GenServer.call ───────► merge the configuration
  │                          ask the store ─────────────► look the query up
  │                            │◄──────────── found ──────┘
  │◄──── {:ok, coords} ────────┘
  │                            │◄────────── not found ────┘
  │                          provider.geocode/2
  │                            └─ Geocoder.Request
  │                                 └─ HTTP client ──► provider API
  │                          store the result ──────────► update + link
  │◄──── {:ok, coords} ────────┘
  └─ check the worker back in
```

Step by step:

1. `Geocoder.call/2` runs in **your** process. It checks a worker out of the
   pool with `:poolboy.transaction/3` and sends it the request with
   `GenServer.call/3`. Both use the `:timeout` option (5 seconds by default).
2. The worker merges the options of the call over the configuration it was
   started with.
3. Unless `store: false` was given, the worker asks the store for a cached
   result. A hit is returned right away and the provider is never called.
4. On a miss, the worker calls the provider module (`geocode/2` or
   `reverse_geocode/2`). The provider builds a request map and hands it to
   `Geocoder.Request`, which calls the configured HTTP client.
5. A successful result is written to the store and linked to the original
   query, then returned. Errors are returned as they are and never cached.

`Geocoder.call_list/2` follows the same path but skips the store entirely: list
results are never read from or written to the cache.

### Asynchronous calls

With `stream_to: pid`, `Geocoder.call/2` returns as soon as the request is
handed to a worker. The worker starts a task that runs steps 2 to 5 and sends
the result (`{:ok, coords}` or `{:error, reason}`) to `pid`.

## How the configuration is resolved

There are three layers, the later ones taking precedence:

1. the defaults in `Geocoder.Config`
2. the options given to `Geocoder.Supervisor`
3. the options given to `Geocoder.call/2`

```elixir
# 2. for every call made through this supervisor
{Geocoder.Supervisor, worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "abc"]}

# 3. for this call only
Geocoder.call("Toronto, ON", worker_config: [key: "another key"])
```

A `worker_config` given to a call is merged into the one of the pool, so the
call above still uses Google Maps.

A call takes these options:

| Option | Default | |
|---|---|---|
| `:timeout` | `5000` | milliseconds to wait for a free worker, and then for its answer |
| `:store` | `true` | `false` skips the cache lookup (the result is still written to it) |
| `:stream_to` | `nil` | a pid to send the result to, see above |
| `:pool_name` | `:geocoder_workers` | which pool to use |
| `:worker_config` | `[]` | overrides for this call (`:provider`, `:key`, `:http_client`, ...) |

Any other option (`:language`, `:region`, ...) is passed on to the provider,
which keeps the ones it knows.

## The cache

`Geocoder.Store` keeps two maps:

* results, keyed by the [geohash](https://en.wikipedia.org/wiki/Geohash) of
  their coordinates
* links from a normalized address (lower case, punctuation and spaces removed)
  to one of those geohashes

Things worth knowing:

* **Reverse geocoding is approximate by design.** Coordinates are looked up by
  geohash with a precision of 6 by default, a cell of roughly 1.2 km by 0.6 km.
  Two points in the same cell get the same cached answer. Raise
  `store_config: [precision: 8]` (about 38 m by 19 m) if you need finer results,
  or pass `store: false`.
* **It is unbounded and never expires.** Entries stay until the store process
  stops. For a long-running application that geocodes many distinct addresses,
  provide your own store with `:store_module`.
* **It is local to the VM and to the supervisor.** Nodes do not share it, and
  each `Geocoder.Supervisor` has its own.
* **A hit does not depend on the provider.** Changing the provider on a call
  does not bypass a result cached earlier by another provider in the same store.

## Timeouts

Two timeouts apply to a call, and they are independent:

* `:timeout` on `Geocoder.call/2`, 5 seconds by default. When it elapses, the
  **calling process exits**; it does not get an `{:error, _}` tuple. Catch the
  exit if you need to survive it (see the [fallback guide](fallback-provider.md)).
* the receive timeout of the HTTP client, 30 seconds by default
  (`http_client_opts: [recv_timeout: 30_000]`).

With the defaults, the call gives up long before the HTTP request does, and the
worker stays busy until the HTTP request ends. Set the two consistently, for
example a 4 second HTTP timeout under the 5 second call timeout:

```elixir
{Geocoder.Supervisor, worker_config: [http_client_opts: [recv_timeout: 4_000]]}
```

## Extension points

| To change | Implement | Configure with |
|---|---|---|
| the geocoding service | `Geocoder.Provider` | `worker_config: [provider: MyApp.Provider]` |
| the HTTP library | `Geocoder.HttpClient` | `worker_config: [http_client: MyApp.HttpClient]` |
| the JSON library | `Geocoder.JSONCodec` | `worker_config: [json_codec: MyApp.JSON]` |
| the cache | the functions of `Geocoder.Store` | `store_module: MyApp.Store` |
| the worker process | see [Custom workers](custom-workers.md) | `pool_config: [worker_module: MyApp.Worker]` |

A custom store is started by the supervisor with `store_config` as its
argument, so it needs a `child_spec/1`, and it must register itself under
`store_config[:name]`. The worker calls it with that name:

| Function | Called | Must return |
|---|---|---|
| `geocode(name, params)` | before the provider, with `params[:address]` | `{:just, coords}` or `:nothing` |
| `reverse_geocode(name, params)` | before the provider, with `params[:latlng]` | `{:just, coords}` or `:nothing` |
| `update(name, coords)` | after a successful provider call | the stored `%Geocoder.Coords{}` |
| `link(name, params, coords)` | after `update/2`, to tie the query to the result | anything |

## Routing over several pools

A supervisor started with a `:strategy` and `:pools` has a different tree: one
supervisor per pool, each with its own workers and store, plus what the routing
needs.

```
Geocoder.Supervisor
├── Geocoder.Supervisor (google)     pool + store
├── Geocoder.Supervisor (osm)        pool + store
├── Task.Supervisor                  runs the :stream_to calls
└── Geocoder.Router.Registrar        publishes the route
```

The route (strategy, pool names and weights) is kept in a `:persistent_term`,
so reading it costs no message. `Geocoder.call/2` reads it in the calling
process, picks the pools to try, and makes the call described above to each of
them in turn until one succeeds. `Geocoder.Router` has the details, and the
[fallback](fallback-provider.md) and [traffic split](traffic-split.md) guides
show how to use it.

## Telemetry

The worker and `Geocoder.Request` emit telemetry events for each request and
each HTTP call. See `Geocoder.Telemetry`.
