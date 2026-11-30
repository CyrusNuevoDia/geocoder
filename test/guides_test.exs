defmodule Geocoder.GuidesTest do
  # Runs the examples of the guides (guides/*.md), so they keep working.
  # Starts named supervisors, so it cannot be async.
  use ExUnit.Case, async: false

  import Geocoder.Support.Helpers

  alias Geocoder.Providers.Fake

  @address "1991 15th Street, Troy, NY 12180"

  defmodule Down do
    def geocode(_params, _config), do: {:error, :service_down}
  end

  defmodule Slow do
    def geocode(_params, _config) do
      Process.sleep(200)
      {:error, :too_late}
    end
  end

  # guides/fallback-provider.md
  defmodule Geocoding do
    def geocode(query, pools, opts \\ []) do
      Enum.reduce_while(pools, {:error, :no_pool}, fn pool, _previous ->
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

  # guides/custom-workers.md, "Wrapping the default worker"
  defmodule WrappingWorker do
    use GenServer

    def start_link(config), do: GenServer.start_link(__MODULE__, config)

    @impl true
    def init(config), do: {:ok, config}

    @impl true
    def handle_call({operation, _params} = message, from, config) do
      send(config[:worker_config][:data][:test_pid], {:worker_called, operation})

      Geocoder.Worker.handle_call(message, from, config)
    end

    @impl true
    def handle_cast(message, config), do: Geocoder.Worker.handle_cast(message, config)
  end

  # guides/custom-workers.md, throttling
  defmodule ThrottledWorker do
    use GenServer

    def start_link(config), do: GenServer.start_link(__MODULE__, config)

    @impl true
    def init(config), do: {:ok, config}

    @impl true
    def handle_call(message, from, config) do
      {:reply, result, config} = Geocoder.Worker.handle_call(message, from, config)

      GenServer.reply(from, result)
      Process.sleep(100)

      {:noreply, config}
    end

    @impl true
    def handle_cast(message, config), do: Geocoder.Worker.handle_cast(message, config)
  end

  # guides/custom-workers.md, "Writing a worker from scratch"
  defmodule BareWorker do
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

  defp start_pool(name, opts) do
    start_supervised!(
      {Geocoder.Supervisor,
       [
         name: :"#{name}_supervisor",
         pool_name: name,
         store_config: [name: :"#{name}_store"]
       ] ++ opts}
    )
  end

  defp fake, do: [provider: Fake, data: fake_data_cache()]

  describe "multiple pools and fallback" do
    setup do
      start_pool(:primary, worker_config: [provider: Down])
      start_pool(:slow, worker_config: [provider: Slow])
      start_pool(:fallback, worker_config: fake())
      :ok
    end

    test "each pool answers with its own provider" do
      assert {:error, :service_down} = Geocoder.call(@address, pool_name: :primary)
      assert {:ok, coords} = Geocoder.call(@address, pool_name: :fallback)
      assert_new_york(coords)
    end

    test "each pool has its own cache" do
      assert {:ok, _} = Geocoder.call(@address, pool_name: :fallback)

      assert {_links, store, _opts} = Geocoder.Store.state(:fallback_store)
      assert map_size(store) == 1

      assert {_links, store, _opts} = Geocoder.Store.state(:primary_store)
      assert map_size(store) == 0
    end

    test "falls back when the primary returns an error" do
      assert {:ok, coords} = Geocoding.geocode(@address, [:primary, :fallback])
      assert_new_york(coords)
    end

    test "falls back when the primary times out" do
      assert {:ok, coords} = Geocoding.geocode(@address, [:slow, :fallback], timeout: 50)
      assert_new_york(coords)
    end

    test "returns the last error when every pool fails" do
      assert {:error, :service_down} = Geocoding.geocode(@address, [:slow, :primary], timeout: 50)
    end

    test "a single pool can fall back by overriding the provider on the call" do
      result =
        with {:error, _} <- Geocoder.call(@address, pool_name: :primary) do
          Geocoder.call(@address, pool_name: :primary, worker_config: fake())
        end

      assert {:ok, coords} = result
      assert_new_york(coords)
    end
  end

  describe "custom workers" do
    test "a worker wrapping Geocoder.Worker keeps the cache" do
      data = Map.put(fake_data_cache(), :test_pid, self())

      start_pool(:wrapped,
        pool_config: [worker_module: WrappingWorker],
        worker_config: [provider: Fake, data: data]
      )

      assert {:ok, coords} = Geocoder.call(@address, pool_name: :wrapped)
      assert_new_york(coords)
      assert_received {:worker_called, :geocode}

      assert {_links, store, _opts} = Geocoder.Store.state(:wrapped_store)
      assert map_size(store) == 1
    end

    test "a throttled worker answers at once and delays the next request" do
      start_pool(:throttled,
        pool_config: [worker_module: ThrottledWorker, size: 1, max_overflow: 0],
        worker_config: fake()
      )

      started = System.monotonic_time(:millisecond)
      assert {:ok, _} = Geocoder.call(@address, pool_name: :throttled)
      first = System.monotonic_time(:millisecond) - started

      assert {:ok, _} = Geocoder.call(@address, pool_name: :throttled)
      second = System.monotonic_time(:millisecond) - started

      assert first < 100
      assert second >= 100
    end

    test "a worker written from scratch handles every kind of call" do
      start_pool(:bare, pool_config: [worker_module: BareWorker], worker_config: fake())

      assert {:ok, coords} = Geocoder.call(@address, pool_name: :bare)
      assert_new_york(coords)

      assert {:ok, [_ | _]} = Geocoder.call_list(@address, pool_name: :bare)
      assert {:ok, _} = Geocoder.call({51.0775264, 3.7073382}, pool_name: :bare)

      Geocoder.call(@address, pool_name: :bare, stream_to: self())
      assert_receive {:ok, %Geocoder.Coords{}}
    end
  end
end
