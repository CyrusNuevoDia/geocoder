defmodule Geocoder do
  @moduledoc """
  Geocoder is a simple, efficient geocoder/reverse geocoder with a built-in cache support.

  Add `Geocoder.Supervisor` to your supervision tree, then:

      {:ok, coords} = Geocoder.call("Toronto, ON")
      {:ok, coords} = Geocoder.call({43.653226, -79.383184})

  See `Geocoder.Config` for the configuration, and the guides for the
  [architecture](architecture.md) and for more advanced setups.
  """
  alias Geocoder.Worker

  @doc """
  Geocodes the address given as the `:address` option. The other options are the
  ones of `call/2`.

      Geocoder.call(address: "Toronto, ON", language: "es")
  """
  def call(opts) when is_list(opts), do: Worker.geocode(opts)

  @doc """
  Geocodes an address, or reverse geocodes coordinates.

  `query` is an address as a string, or coordinates as a `{lat, lon}` tuple.

  Returns `{:ok, %Geocoder.Coords{}}` or `{:error, reason}`. The result comes from
  the cache when the query was answered before.

      {:ok, coords} = Geocoder.call("Toronto, ON")
      {:ok, coords} = Geocoder.call({43.653226, -79.383184})

  ## Options

    * `:timeout` - how long to wait for the result, in milliseconds. Defaults to 5000.
      The calling process exits when it elapses
    * `:store` - `false` skips the cache lookup. Defaults to `true`
    * `:stream_to` - a pid. The call returns `:ok` at once and the result is sent to
      that process as a message
    * `:pool_name` - the pool to use. Defaults to `:geocoder_workers`. It bypasses the
      `:strategy` of the supervisor, if it has one
    * `:supervisor` - the name of the supervisor whose `:strategy` routes the call, when
      you started one with another name than `Geocoder.Supervisor`
    * `:worker_config` - overrides of the worker configuration for this call, such as
      `[provider: Geocoder.Providers.GoogleMaps, key: "..."]`

  Any other option, such as `:language`, is passed on to the provider.
  """
  def call(q, opts \\ [])
  def call(q, opts) when is_binary(q), do: Worker.geocode(opts ++ [address: q])

  def call({lat, lon} = q, opts),
    do: Worker.reverse_geocode(opts ++ [lat: lat, lon: lon, latlng: q])

  def call(%{lat: lat, lon: lon}, opts), do: call([latlng: {lat, lon}] ++ opts)

  @doc """
  Same as `call/2`, but returns all the results of the provider:
  `{:ok, [%Geocoder.Coords{}]}` or `{:error, reason}`.

  List results are never read from or written to the cache.

      {:ok, list} = Geocoder.call_list("Toronto, ON")
  """
  def call_list(q, opts \\ [])
  def call_list(q, opts) when is_binary(q), do: Worker.geocode_list(opts ++ [address: q])
  def call_list({_, _} = q, opts), do: Worker.reverse_geocode_list(opts ++ [latlng: q])
end
