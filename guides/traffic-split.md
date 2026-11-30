# Splitting traffic between providers

With the `:split` strategy, `Geocoder.Supervisor` sends each call to one of
several pools according to weights you choose. It is useful to:

* try a new provider on a small share of the traffic before switching to it
* spread requests over two providers to stay under their quotas
* compare the answers or the latency of two providers on real traffic

## Setting it up

Give the supervisor the `:split` strategy, and a `:weight` to each pool:

```elixir
children = [
  {Geocoder.Supervisor,
   strategy: :split,
   pools: [
     [
       pool_name: :google,
       weight: 90,
       worker_config: [
         provider: Geocoder.Providers.GoogleMaps,
         key: System.fetch_env!("GOOGLE_MAPS_KEY")
       ]
     ],
     [pool_name: :osm, weight: 10, worker_config: [provider: Geocoder.Providers.OpenStreetMaps]]
   ]}
]
```

Then call Geocoder as usual. About 90% of the calls go to `:google` and 10% to
`:osm`:

```elixir
{:ok, coords} = Geocoder.call("Toronto, ON")
{:ok, list} = Geocoder.call_list("Toronto, ON")
```

Weights are positive integers and do not have to add up to 100: `3` and `1`
split the traffic 75% / 25%. A pool without a `:weight` has a weight of 1, so
pools without weights share the traffic equally.

The other options of a pool, and the options shared by all the pools, are the
same as for the [fallback strategy](fallback-provider.md#options-of-a-pool).

## Random or sticky

By default the pool is picked at random for each call. The split is then exact
over a large number of calls, but the same address can be answered by one
provider now and by another one later.

With `sticky: true`, the pool is picked from the query itself, so the same
address or the same coordinates always go to the same pool:

```elixir
{Geocoder.Supervisor,
 strategy: :split,
 sticky: true,
 pools: [
   [pool_name: :google, weight: 90, worker_config: [...]],
   [pool_name: :osm, weight: 10]
 ]}
```

| | Random (default) | Sticky |
|---|---|---|
| The split is over | calls | distinct queries |
| Same query, same provider | no | yes |
| Cache | a query can end up cached once per pool | a query is cached in one pool only |
| A very frequent address | spread over the pools | all its calls go to one pool, which skews the split |

Addresses are compared without regard to case and surrounding spaces.
Coordinates must be exactly equal to go to the same pool.

## When the picked pool fails

By default the call returns the error of the pool that was picked. The other
pools are not tried, which keeps the failures of a new provider visible.

With `fallback: true`, the other pools are tried when the picked one fails, in
the order they are listed:

```elixir
{Geocoder.Supervisor,
 strategy: :split,
 fallback: true,
 pools: [
   [pool_name: :google, weight: 90, worker_config: [...]],
   [pool_name: :osm, weight: 10]
 ]}
```

What counts as a failure, and what the call returns when every pool fails, is
described in the [fallback guide](fallback-provider.md#what-counts-as-a-failure).
In both cases a timeout returns `{:error, :timeout}` instead of exiting the
calling process.

## Watching the split

Each routed call emits a `[:geocoder, :route, :stop]` telemetry event. Its
`:pool` is the pool that produced the result:

```elixir
:telemetry.attach(
  "geocoder-split",
  [:geocoder, :route, :stop],
  fn _event, %{duration: duration}, %{pool: pool, result: result}, _config ->
    MyApp.Metrics.timing("geocoder.route", duration, pool: pool, result: result)
  end,
  nil
)
```

To compare the providers themselves, use the `[:geocoder, :request, :stop]`
event, which has the provider and whether the result came from the cache. See
`Geocoder.Telemetry`.

## Bypassing the split

`pool_name:` on a call sends it to that pool, whatever the weights:

```elixir
Geocoder.call("Toronto, ON", pool_name: :osm)
```
