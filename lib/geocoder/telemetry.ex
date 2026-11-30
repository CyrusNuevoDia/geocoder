defmodule Geocoder.Telemetry do
  @moduledoc """
  Geocoder emits the following [telemetry](https://hexdocs.pm/telemetry) events.

  All of them are spans (see `:telemetry.span/3`): a `:start` event, then either a
  `:stop` or an `:exception` event. The `:start` event has the `:system_time`
  and `:monotonic_time` measurements, the other two have `:duration` and
  `:monotonic_time`. Times are in `:native` units.

  No event carries what was looked up: the address, the coordinates, the query
  parameters and the provider key never appear in the metadata.

  ## `[:geocoder, :request, :start | :stop | :exception]`

  One geocode or reverse geocode, cache lookup included. It is emitted from the
  worker process, so the duration does not include the time spent waiting for a
  worker from the pool.

  Metadata:

    * `:operation` - `:geocode`, `:geocode_list`, `:reverse_geocode` or
      `:reverse_geocode_list`
    * `:provider` - the provider module, e.g. `Geocoder.Providers.OpenStreetMaps`
    * `:cache` (`:stop` only) - `:hit` when the result came from the store,
      `:miss` when the store had nothing and the provider was called, `:bypass`
      when the store was not asked (`store: false`, or a `*_list` call)
    * `:result` (`:stop` only) - `:ok` or `:error`

  ## `[:geocoder, :route, :start | :stop | :exception]`

  One call routed over the pools of a supervisor started with a `:strategy` (see
  `Geocoder.Router`), all its attempts included. It is emitted from the calling process.
  Each attempt also emits its own `[:geocoder, :request, ...]` events.

  Metadata:

    * `:supervisor` - the name of the supervisor, `Geocoder.Supervisor` by default
    * `:strategy` - `:fallback` or `:split`
    * `:operation` - as above
    * `:attempts` (`:stop` only) - the names of the pools that were tried, in order
    * `:pool` (`:stop` only) - the last pool that was tried, the one the result comes from
    * `:result` (`:stop` only) - `:ok` or `:error`

  ## `[:geocoder, :http, :request, :start | :stop | :exception]`

  The HTTP request made to the provider, whatever the HTTP client.

  Metadata:

    * `:http_client` - the client module, e.g. `Geocoder.HttpClient.Httpoison`
    * `:method` - the HTTP method, e.g. `:get`
    * `:url` - the URL, without its query string
    * `:status_code` (`:stop` only) - when the client returned a response
    * `:error` (`:stop` only) - the error returned by the client, when it failed

  The `:exception` events also have the standard `:kind`, `:reason` and
  `:stacktrace` metadata.

  ## Example

      :telemetry.attach(
        "log-geocoder-requests",
        [:geocoder, :request, :stop],
        fn _event, %{duration: duration}, metadata, _config ->
          ms = System.convert_time_unit(duration, :native, :millisecond)
          IO.puts("\#{metadata.operation} via \#{inspect(metadata.provider)}: " <>
                    "\#{metadata.result} (cache \#{metadata.cache}) in \#{ms}ms")
        end,
        nil
      )
  """
end
