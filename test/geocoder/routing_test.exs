defmodule Geocoder.RoutingTest do
  # Starts named supervisors and attaches global telemetry handlers
  use ExUnit.Case, async: false

  alias Geocoder.Coords

  @address "1991 15th Street, Troy, NY 12180"

  defmodule Down do
    def geocode(_params, _config), do: {:error, :service_down}
    def geocode_list(_params, _config), do: {:error, :service_down}
    def reverse_geocode(_params, _config), do: {:error, :service_down}
  end

  defmodule Slow do
    def geocode(_params, _config) do
      Process.sleep(200)
      {:error, :too_late}
    end
  end

  # Two providers that answer with different coordinates, to tell which pool answered
  defmodule One do
    def geocode(_params, _config), do: {:ok, %Coords{lat: 1.0, lon: 1.0}}
    def geocode_list(_params, _config), do: {:ok, [%Coords{lat: 1.0, lon: 1.0}]}
    def reverse_geocode(_params, _config), do: {:ok, %Coords{lat: 1.0, lon: 1.0}}
  end

  defmodule Two do
    def geocode(_params, _config), do: {:ok, %Coords{lat: 2.0, lon: 2.0}}
    def geocode_list(_params, _config), do: {:ok, [%Coords{lat: 2.0, lon: 2.0}]}
    def reverse_geocode(_params, _config), do: {:ok, %Coords{lat: 2.0, lon: 2.0}}
  end

  defp pool(name, provider, opts \\ []) do
    [pool_name: name, worker_config: [provider: provider]] ++ opts
  end

  defp start_router(opts), do: start_supervised!({Geocoder.Supervisor, opts})

  defp attach_route_events(context) do
    test_pid = self()
    handler_id = {__MODULE__, context.test}

    :telemetry.attach(
      handler_id,
      [:geocoder, :route, :stop],
      fn _event, measurements, metadata, _config ->
        send(test_pid, {:route, measurements, Map.delete(metadata, :telemetry_span_context)})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  describe "fallback strategy" do
    test "uses the first pool when it answers" do
      start_router(strategy: :fallback, pools: [pool(:one, One), pool(:two, Two)])

      assert {:ok, %Coords{lat: 1.0}} = Geocoder.call(@address)
    end

    test "falls back when a pool returns an error" do
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:two, Two)])

      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call(@address)
    end

    test "falls back when a pool times out" do
      start_router(strategy: :fallback, pools: [pool(:slow, Slow), pool(:two, Two)])

      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call(@address, timeout: 50)
    end

    test "falls back when a pool is not running" do
      supervisor = start_router(strategy: :fallback, pools: [pool(:one, One), pool(:two, Two)])

      [stopped] =
        for {id, _pid, :supervisor, _} <- Supervisor.which_children(supervisor),
            id |> to_string() |> String.ends_with?(".one"),
            do: id

      :ok = Supervisor.terminate_child(supervisor, stopped)

      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call(@address)
    end

    test "returns the error of the last pool when they all fail" do
      start_router(strategy: :fallback, pools: [pool(:slow, Slow), pool(:down, Down)])

      assert {:error, :service_down} = Geocoder.call(@address, timeout: 50)
    end

    test "returns an error instead of exiting when the last pool times out" do
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:slow, Slow)])

      assert {:error, :timeout} = Geocoder.call(@address, timeout: 50)
    end

    test "routes call_list and reverse geocoding" do
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:two, Two)])

      assert {:ok, [%Coords{lat: 2.0}]} = Geocoder.call_list(@address)
      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call({43.65, -79.38})
    end

    test "routes stream_to calls" do
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:two, Two)])

      assert :ok = Geocoder.call(@address, stream_to: self())
      assert_receive {:ok, %Coords{lat: 2.0}}
    end

    test "a pool_name on the call bypasses the routing" do
      start_router(strategy: :fallback, pools: [pool(:one, One), pool(:two, Two)])

      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call(@address, pool_name: :two)
    end

    test "gives each pool its own store" do
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:two, Two)])

      assert {:ok, _} = Geocoder.call(@address)

      assert {_links, store, _opts} = Geocoder.Store.state(:two_store)
      assert map_size(store) == 1
      assert {_links, store, _opts} = Geocoder.Store.state(:down_store)
      assert map_size(store) == 0
    end

    test "uses the top level options as defaults for every pool" do
      defmodule ShowConfig do
        def geocode(_params, config), do: {:error, Keyword.take(config, [:key, :json_codec])}
      end

      start_router(
        strategy: :fallback,
        worker_config: [key: "SHARED", json_codec: :shared_codec],
        pools: [
          pool(:down, Down),
          [pool_name: :show, worker_config: [provider: ShowConfig, key: "OWN"]]
        ]
      )

      assert {:error, config} = Geocoder.call(@address)
      assert config[:key] == "OWN"
      assert config[:json_codec] == :shared_codec
    end
  end

  describe "split strategy" do
    test "sends calls to the pools according to their weights" do
      :rand.seed(:exsss, {1, 2, 3})

      start_router(
        strategy: :split,
        pools: [pool(:one, One, weight: 80), pool(:two, Two, weight: 20)]
      )

      lats =
        for _ <- 1..500 do
          {:ok, %Coords{lat: lat}} = Geocoder.call(@address, store: false)
          lat
        end

      assert Enum.count(lats, &(&1 == 1.0)) in 360..440
      assert Enum.count(lats, &(&1 == 2.0)) in 60..140
    end

    test "sends the same query to the same pool when sticky" do
      start_router(
        strategy: :split,
        sticky: true,
        pools: [pool(:one, One, weight: 50), pool(:two, Two, weight: 50)]
      )

      lats =
        for _ <- 1..50 do
          {:ok, %Coords{lat: lat}} = Geocoder.call(@address, store: false)
          lat
        end

      assert [_lat] = Enum.uniq(lats)
    end

    test "returns the error of the picked pool by default" do
      start_router(
        strategy: :split,
        pools: [pool(:down, Down, weight: 1), pool(:also_down, Down, weight: 1)]
      )

      assert {:error, :service_down} = Geocoder.call(@address)
    end

    test "does not try the other pools by default", context do
      attach_route_events(context)

      start_router(
        strategy: :split,
        pools: [pool(:down, Down, weight: 1), pool(:also_down, Down, weight: 1)]
      )

      assert {:error, :service_down} = Geocoder.call(@address)
      assert_received {:route, _, %{attempts: [_only_one]}}
    end

    test "tries the other pools with fallback: true", context do
      attach_route_events(context)

      start_router(
        strategy: :split,
        fallback: true,
        pools: [pool(:down, Down, weight: 1_000_000), pool(:two, Two, weight: 1)]
      )

      results = for _ <- 1..20, do: Geocoder.call(@address, store: false)

      assert Enum.all?(results, &match?({:ok, %Coords{lat: 2.0}}, &1))
      assert_received {:route, _, %{attempts: [:down, :two], pool: :two, result: :ok}}
    end
  end

  describe "telemetry" do
    test "emits a route event with the attempts", context do
      attach_route_events(context)
      start_router(strategy: :fallback, pools: [pool(:down, Down), pool(:two, Two)])

      assert {:ok, _} = Geocoder.call(@address)

      assert_received {:route, measurements, metadata}
      assert is_integer(measurements.duration)

      assert metadata == %{
               supervisor: Geocoder.Supervisor,
               strategy: :fallback,
               operation: :geocode,
               pool: :two,
               attempts: [:down, :two],
               result: :ok
             }
    end

    test "reports an error result", context do
      attach_route_events(context)
      start_router(strategy: :fallback, pools: [pool(:down, Down)])

      assert {:error, :service_down} = Geocoder.call(@address)
      assert_received {:route, _, %{pool: :down, attempts: [:down], result: :error}}
    end
  end

  describe "several supervisors" do
    test "a named routing supervisor is selected with the supervisor option" do
      start_router(strategy: :fallback, pools: [pool(:one, One)])
      start_router(name: :batch, strategy: :fallback, pools: [pool(:batch_two, Two)])

      assert {:ok, %Coords{lat: 1.0}} = Geocoder.call(@address)
      assert {:ok, %Coords{lat: 2.0}} = Geocoder.call(@address, supervisor: :batch)
    end

    test "raises for a supervisor that has no routing" do
      assert_raise ArgumentError, ~r/:unknown/, fn ->
        Geocoder.call(@address, supervisor: :unknown)
      end
    end

    test "stops routing once the supervisor is stopped" do
      start_router(name: :short_lived, strategy: :fallback, pools: [pool(:one, One)])
      assert {:ok, _} = Geocoder.call(@address, supervisor: :short_lived)

      :ok = stop_supervised(:short_lived)

      assert_raise ArgumentError, fn -> Geocoder.call(@address, supervisor: :short_lived) end
    end
  end

  describe "without a strategy" do
    test "a timeout still exits the caller" do
      start_supervised!({Geocoder.Supervisor, worker_config: [provider: Slow]})

      assert {:timeout, _} = catch_exit(Geocoder.call(@address, timeout: 50))
    end
  end

  describe "invalid configuration" do
    test "fails to start" do
      Process.flag(:trap_exit, true)

      assert {:error, {%ArgumentError{}, _stacktrace}} =
               Geocoder.Supervisor.start_link(name: :invalid, strategy: :nope, pools: [])
    end
  end
end
