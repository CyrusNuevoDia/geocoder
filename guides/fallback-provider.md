# Falling back to another provider

Geocoding services go down, time out and enforce quotas. With the `:fallback`
strategy, `Geocoder.Supervisor` tries a second provider when the first one
fails, without any change to your calls.

## Setting it up

Give the supervisor a `:strategy` and the list of `:pools` to try, in order:

```elixir
children = [
  {Geocoder.Supervisor,
   strategy: :fallback,
   pools: [
     [
       pool_name: :google,
       worker_config: [
         provider: Geocoder.Providers.GoogleMaps,
         key: System.fetch_env!("GOOGLE_MAPS_KEY")
       ]
     ],
     [pool_name: :osm, worker_config: [provider: Geocoder.Providers.OpenStreetMaps]]
   ]}
]
```

Then call Geocoder as usual:

```elixir
{:ok, coords} = Geocoder.call("Toronto, ON")
{:ok, coords} = Geocoder.call({43.653226, -79.383184})
{:ok, list} = Geocoder.call_list("Toronto, ON")
```

Each call goes to `:google` first. If it fails, the same call is made to
`:osm`. You get the first success, or the error of the last pool.

Each pool has its own workers, so a slow first provider cannot use up the
workers the second one needs. You can list more than two pools.

## Options of a pool

Each entry of `:pools` needs a `:pool_name` and takes the per-pool options of
`Geocoder.Config`: `:worker_config`, `:pool_config`, `:store_config` and
`:store_module`.

The same options given to the supervisor itself are defaults for every pool.
Here both pools use Req with a 4 second timeout:

```elixir
{Geocoder.Supervisor,
 strategy: :fallback,
 worker_config: [
   http_client: Geocoder.HttpClient.Req,
   http_client_opts: [receive_timeout: 4_000]
 ],
 pools: [
   [pool_name: :google, worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "..."]],
   [pool_name: :osm]
 ]}
```

## What counts as a failure

The next pool is tried when a pool:

* returns `{:error, reason}`: the provider answered with an error, the HTTP
  request failed, or nothing was found
* does not answer within the `:timeout` of the call
* is not running

When the last pool fails too, the call returns its error: `{:error, reason}`,
`{:error, :timeout}` or `{:error, :noproc}`. Unlike a call to a supervisor
without a strategy, **a timeout does not exit the calling process**.

Things to keep in mind:

* **Time adds up.** The `:timeout` (5 seconds by default) applies to each
  pool, so a call can take up to the timeout multiplied by the number of pools.
* **Not found is also a failure.** A provider that cannot find an address
  returns an error, so the next pool is tried. That is often what you want,
  since providers know different addresses.
* **Each pool has its own cache**, named `:"<pool_name>_store"`. An address
  answered by the second pool is cached there only, so the first pool is asked
  again next time.
* **`pool_name:` on a call bypasses the strategy**:
  `Geocoder.call("Toronto, ON", pool_name: :osm)` only asks `:osm`, and behaves
  like a call to a plain pool (a timeout exits).

## Seeing when the fallback is used

Each routed call emits a `[:geocoder, :route, :stop]` telemetry event with the
pools it tried:

```elixir
:telemetry.attach(
  "geocoder-fallbacks",
  [:geocoder, :route, :stop],
  fn _event, _measurements, %{attempts: attempts, pool: pool, result: result}, _config ->
    if length(attempts) > 1 do
      MyApp.Metrics.increment("geocoder.fallback", pool: pool, result: result)
    end
  end,
  nil
)
```

See `Geocoder.Telemetry` for all the metadata.

## Several routed supervisors

A supervisor with a strategy can be given a `:name` like any other. Select it
with the `:supervisor` option of the call:

```elixir
{Geocoder.Supervisor, name: :batch_geocoder, strategy: :fallback, pools: [...]}

Geocoder.call("Toronto, ON", supervisor: :batch_geocoder)
```

Without that option, calls use the supervisor with the default name,
`Geocoder.Supervisor`.

## Writing the logic yourself

The strategy covers the common case. If you need something else, such as
falling back only on some errors, or different options per attempt, start the
pools yourself as described in [Multiple pools](multiple-pools.md) and decide
in your own code. A failure then shows up in two ways: an `{:error, reason}`
result, or an exit of the calling process on a timeout.

```elixir
defmodule MyApp.Geocoding do
  @pools [:primary, :fallback]

  def geocode(query, opts \\ []) do
    Enum.reduce_while(@pools, {:error, :no_pool}, fn pool, _previous ->
      case call(query, [pool_name: pool] ++ opts) do
        {:ok, coords} -> {:halt, {:ok, coords}}
        error -> {:cont, error}
      end
    end)
  end

  defp call(query, opts) do
    Geocoder.call(query, opts)
  catch
    :exit, {:timeout, _} -> {:error, :timeout}
  end
end
```

The exit reason of a timeout contains the arguments of the call, the address
included. The function above drops it; do the same if you log it.

With a single pool, you can also override the provider on a second call. The
`worker_config` of the call is merged into the one of the pool:

```elixir
with {:error, _} <- Geocoder.call(query) do
  Geocoder.call(query,
    worker_config: [provider: Geocoder.Providers.OpenCageData, key: "another key"]
  )
end
```
