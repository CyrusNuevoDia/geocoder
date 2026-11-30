# Falling back to another provider

Geocoding services go down, time out and enforce quotas. This guide shows how
to try a second provider when the first one fails.

Geocoder does not do this on its own: there is no built-in retry, fallback or
circuit breaker. You compose it from two pools and a small function.

## Two pools

Start a primary and a fallback pool, as described in
[Multiple pools](multiple-pools.md):

```elixir
children = [
  {Geocoder.Supervisor,
   name: MyApp.Geocoder.Primary,
   pool_name: :primary,
   store_config: [name: :primary_store],
   worker_config: [
     provider: Geocoder.Providers.GoogleMaps,
     key: System.fetch_env!("GOOGLE_MAPS_KEY"),
     http_client_opts: [recv_timeout: 4_000]
   ]},
  {Geocoder.Supervisor,
   name: MyApp.Geocoder.Fallback,
   pool_name: :fallback,
   store_config: [name: :fallback_store],
   worker_config: [
     provider: Geocoder.Providers.OpenStreetMaps,
     http_client_opts: [recv_timeout: 4_000]
   ]}
]
```

Separate pools mean a slow primary provider cannot use up the workers the
fallback needs.

## Trying them in order

A failure shows up in one of two ways, and the function has to deal with both:

* the provider answers with an error, or the HTTP request fails:
  `Geocoder.call/2` returns `{:error, reason}`
* no worker is free, or the worker does not answer within `:timeout`: the
  **calling process exits**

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

```elixir
{:ok, coords} = MyApp.Geocoding.geocode("Toronto, ON")
```

`MyApp.Geocoding.geocode/2` returns the first success, or the error of the last
pool it tried.

Things to keep in mind:

* **Time adds up.** With the default 5 second `:timeout`, a caller can wait 5
  seconds for the primary and then 5 more for the fallback. Pass a shorter
  `timeout:` to the primary if that is too long.
* **Not found is also an error.** A provider that cannot find an address
  returns an error, and the next pool is tried. That is often what you want,
  since providers know different addresses.
* **The exit reason of a timeout contains the arguments of the call**, the
  address included. The function above drops it; do the same if you log it.
* **Each pool has its own cache.** An address answered by the fallback is
  cached in the fallback's store only, so the primary is tried again next time.

## Seeing when the fallback is used

Every request emits a telemetry event with its provider and result, so you can
count failures per provider without touching the function above:

```elixir
:telemetry.attach(
  "geocoder-failures",
  [:geocoder, :request, :stop],
  fn _event, _measurements, %{provider: provider, result: result}, _config ->
    if result == :error, do: MyApp.Metrics.increment("geocoder.error", provider: provider)
  end,
  nil
)
```

A timeout does not produce a `:stop` event in time for the caller, since the
worker is still busy when the caller gives up. Count `{:error, :timeout}` in
`MyApp.Geocoding` if you need those.

## With a single pool

If you do not need separate workers, one pool is enough. Override the provider
on the second call:

```elixir
def geocode(query) do
  with {:error, _} <- Geocoder.call(query) do
    Geocoder.call(query,
      worker_config: [provider: Geocoder.Providers.OpenCageData, key: "another key"]
    )
  end
end
```

The `worker_config` of the call is merged into the one of the pool: everything
you do not override (the HTTP client and its options, the JSON codec) stays as
configured. Both calls share the workers and the cache of that pool.
