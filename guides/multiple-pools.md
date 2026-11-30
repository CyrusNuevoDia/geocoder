# Multiple pools

One `Geocoder.Supervisor` gives you one pool of workers, one configuration and
one cache. You can start several of them, for example to:

* use two providers side by side, each with its own key
* give a batch job its own workers so it cannot starve interactive requests

If what you want is a fallback provider or a percentage of the traffic on each
provider, you do not need this guide: a single supervisor does it with a
`:strategy`. See [Falling back to another provider](fallback-provider.md) and
[Splitting traffic between providers](traffic-split.md).

## Starting several supervisors

Give each supervisor three distinct names: its own `:name`, a `:pool_name`, and
a name for its store.

```elixir
children = [
  {Geocoder.Supervisor,
   name: MyApp.Geocoder.OSM,
   pool_name: :osm,
   store_config: [name: :osm_store]},
  {Geocoder.Supervisor,
   name: MyApp.Geocoder.Google,
   pool_name: :google,
   store_config: [name: :google_store],
   worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "some_api_key"]}
]

Supervisor.start_link(children, strategy: :one_for_one)
```

All three default to a fixed name (`Geocoder.Supervisor`, `:geocoder_workers`
and `:geocoder_store`), so one of your supervisors may keep the defaults. Two
that share any of these names will not start together.

## Choosing the pool

Pass `:pool_name` on the call. Without it, the default pool
`:geocoder_workers` is used.

```elixir
Geocoder.call("Toronto, ON", pool_name: :osm)
Geocoder.call({43.653226, -79.383184}, pool_name: :google)
Geocoder.call_list("Toronto, ON", pool_name: :google)
```

A small module of your own keeps the pool names in one place:

```elixir
defmodule MyApp.Geocoding do
  def osm(query, opts \\ []), do: Geocoder.call(query, [pool_name: :osm] ++ opts)
  def google(query, opts \\ []), do: Geocoder.call(query, [pool_name: :google] ++ opts)
end
```

## Sizing a pool

`pool_config` takes the Poolboy options:

```elixir
{Geocoder.Supervisor,
 name: MyApp.Geocoder.Batch,
 pool_name: :batch,
 store_config: [name: :batch_store],
 pool_config: [size: 2, max_overflow: 0]}
```

* `:size` is the number of workers kept running (4 by default)
* `:max_overflow` is how many extra workers may be started under load (2 by
  default)

`size + max_overflow` is the largest number of requests the pool sends to its
provider at once. Callers beyond that wait for a worker, up to the `:timeout`
of their call.

## Each pool has its own cache

Every supervisor starts its own store, so a result cached through `:osm` is not
visible through `:google`. That is usually what you want when the providers
differ, since their results do too.
