# Custom workers

The processes in the pool are `Geocoder.Worker` by default. You can put your own
module there to run code around every request, such as logging, throttling or
metrics that need more than the [telemetry events](`Geocoder.Telemetry`).

If you only want to talk to another geocoding service, you do not need a custom
worker: write a `Geocoder.Provider` instead.

## What a worker must do

A worker is a process started by Poolboy and called by `Geocoder.call/2`. It
must:

* export `start_link/1`. The argument is the whole configuration of the
  supervisor, as returned by `Geocoder.Config.all/1`
* answer `GenServer.call(worker, {operation, params})` with `{:ok, result}` or
  `{:error, reason}`
* handle `GenServer.cast(worker, {operation, params, stream_to})`, used when the
  caller passed `:stream_to`, by sending the result to `stream_to`

`operation` is one of `:geocode`, `:reverse_geocode`, `:geocode_list` and
`:reverse_geocode_list`. `params` is the keyword list of the call: `:address`
or `:latlng`, `:store`, and anything else the caller passed.

## Wrapping the default worker

The simplest custom worker keeps the behaviour of `Geocoder.Worker` (cache,
provider call, telemetry) and adds something around it. Its callbacks can
delegate to the ones of `Geocoder.Worker`:

```elixir
defmodule MyApp.GeocoderWorker do
  use GenServer

  require Logger

  def start_link(config), do: GenServer.start_link(__MODULE__, config)

  @impl true
  def init(config), do: {:ok, config}

  @impl true
  def handle_call({operation, _params} = message, from, config) do
    Logger.debug("geocoder #{operation} on #{inspect(self())}")

    Geocoder.Worker.handle_call(message, from, config)
  end

  @impl true
  def handle_cast(message, config), do: Geocoder.Worker.handle_cast(message, config)
end
```

Then tell the pool to use it:

```elixir
{Geocoder.Supervisor, pool_config: [worker_module: MyApp.GeocoderWorker]}
```

Since each worker handles one request at a time, this is also a simple place to
slow requests down. A pool of one worker that pauses for a second after each
request never sends more than one request per second:

```elixir
defmodule MyApp.ThrottledWorker do
  use GenServer

  def start_link(config), do: GenServer.start_link(__MODULE__, config)

  @impl true
  def init(config), do: {:ok, config}

  @impl true
  def handle_call(message, from, config) do
    {:reply, result, config} = Geocoder.Worker.handle_call(message, from, config)

    # answer the caller first, then make the next one wait
    GenServer.reply(from, result)
    Process.sleep(1_000)

    {:noreply, config}
  end

  @impl true
  def handle_cast(message, config), do: Geocoder.Worker.handle_cast(message, config)
end
```

```elixir
{Geocoder.Supervisor,
 pool_config: [worker_module: MyApp.ThrottledWorker, size: 1, max_overflow: 0]}
```

Callers queue for the worker while it pauses, and each of them only waits for
its own `:timeout`, so this suits background jobs better than web requests.

## Writing a worker from scratch

You can also handle the messages yourself. This worker calls the provider
directly:

```elixir
defmodule MyApp.BareWorker do
  use GenServer

  def start_link(config), do: GenServer.start_link(__MODULE__, config)

  @impl true
  def init(config), do: {:ok, config}

  @impl true
  def handle_call({operation, params}, _from, config) do
    {:reply, run(operation, params, config), config}
  end

  @impl true
  def handle_cast({operation, params, stream_to}, config) do
    send(stream_to, run(operation, params, config))
    {:noreply, config}
  end

  defp run(operation, params, config) do
    worker_config = Keyword.merge(config[:worker_config], params[:worker_config] || [])

    provider_config =
      Keyword.take(worker_config, [:http_client, :http_client_opts, :json_codec, :key, :data])

    apply(worker_config[:provider], operation, [params, provider_config])
  end
end
```

A worker written this way gets nothing for free: it has no cache, emits no
`[:geocoder, :request, ...]` telemetry event, and blocks while a `:stream_to`
request runs. The store is still started by the supervisor, under
`config[:store_config][:name]`, if you want to use it.
