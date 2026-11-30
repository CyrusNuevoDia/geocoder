defmodule Geocoder.TelemetryTest do
  # Telemetry handlers are global, so this must not run alongside other tests
  # emitting the same events.
  use ExUnit.Case, async: false

  import Geocoder.Support.Helpers
  import Hammox

  alias Geocoder.Providers.Fake
  alias Geocoder.TelemetryTest.ErrorProvider

  setup :verify_on_exit!

  @events [
    [:geocoder, :request, :start],
    [:geocoder, :request, :stop],
    [:geocoder, :request, :exception],
    [:geocoder, :http, :request, :start],
    [:geocoder, :http, :request, :stop],
    [:geocoder, :http, :request, :exception]
  ]

  @address "1991 15th Street, Troy, NY 12180"

  defmodule ErrorProvider do
    def geocode(_params, _config), do: {:error, :boom}
  end

  setup context do
    test_pid = self()
    handler_id = {__MODULE__, context.test}

    :telemetry.attach_many(
      handler_id,
      @events,
      fn event, measurements, metadata, _config ->
        # :telemetry.span/3 adds its own correlation reference
        metadata = Map.delete(metadata, :telemetry_span_context)
        send(test_pid, {:telemetry, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  describe "[:geocoder, :http, :request]" do
    @request %{method: :get, url: "https://example.com/search", query_params: %{q: @address}}
    @config [http_client: Geocoder.HttpClientMock, json_codec: Jason]

    test "emits start and stop with the status code" do
      expect(Geocoder.HttpClientMock, :request, fn _req, _config ->
        {:ok, %{status_code: 200, headers: [], body: %{}}}
      end)

      assert {:ok, %{status_code: 200}} = Geocoder.Request.request(@request, @config)

      assert_received {:telemetry, [:geocoder, :http, :request, :start], start, start_meta}
      assert is_integer(start.system_time)

      assert start_meta == %{
               http_client: Geocoder.HttpClientMock,
               method: :get,
               url: "https://example.com/search"
             }

      assert_received {:telemetry, [:geocoder, :http, :request, :stop], stop, stop_meta}
      assert is_integer(stop.duration)

      assert stop_meta == %{
               http_client: Geocoder.HttpClientMock,
               method: :get,
               url: "https://example.com/search",
               status_code: 200
             }
    end

    test "emits stop with the error when the client fails" do
      expect(Geocoder.HttpClientMock, :request, fn _req, _config -> {:error, :timeout} end)

      assert {:error, :timeout} = Geocoder.Request.request(@request, @config)

      assert_received {:telemetry, [:geocoder, :http, :request, :stop], _, stop_meta}
      assert stop_meta.error == :timeout
      refute Map.has_key?(stop_meta, :status_code)
    end

    test "strips any query string from the url" do
      expect(Geocoder.HttpClientMock, :request, fn _req, _config ->
        {:ok, %{status_code: 200, headers: [], body: %{}}}
      end)

      request = %{@request | url: "https://example.com/search?key=SECRET&q=Troy"}
      assert {:ok, _} = Geocoder.Request.request(request, @config)

      assert_received {:telemetry, [:geocoder, :http, :request, :start], _, start_meta}
      assert_received {:telemetry, [:geocoder, :http, :request, :stop], _, stop_meta}
      assert start_meta.url == "https://example.com/search"
      assert stop_meta.url == "https://example.com/search"
    end

    test "emits exception when the client raises" do
      expect(Geocoder.HttpClientMock, :request, fn _req, _config -> raise "boom" end)

      assert_raise RuntimeError, "boom", fn -> Geocoder.Request.request(@request, @config) end

      assert_received {:telemetry, [:geocoder, :http, :request, :exception], measurements, meta}
      assert is_integer(measurements.duration)
      assert meta.kind == :error
      assert meta.url == "https://example.com/search"
    end
  end

  describe "[:geocoder, :request]" do
    setup do
      start_supervised!({Geocoder.Supervisor, provider_test_config("fake", "NO_API_KEY")})
      :ok
    end

    test "reports a cache miss, then a cache hit for the same address" do
      assert {:ok, _} = Geocoder.call(@address)

      assert_receive {:telemetry, [:geocoder, :request, :start], start, start_meta}
      assert is_integer(start.system_time)
      assert start_meta == %{operation: :geocode, provider: Fake}

      assert_receive {:telemetry, [:geocoder, :request, :stop], stop, stop_meta}
      assert is_integer(stop.duration)
      assert stop_meta == %{operation: :geocode, provider: Fake, cache: :miss, result: :ok}

      # link/3 is a cast: make sure the store has processed it
      Geocoder.Store.state(:geocoder_store)

      assert {:ok, _} = Geocoder.call(@address)

      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}
      assert stop_meta == %{operation: :geocode, provider: Fake, cache: :hit, result: :ok}
    end

    test "reports a bypass when the store is disabled" do
      assert {:ok, _} = Geocoder.call(@address, store: false)

      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}
      assert stop_meta == %{operation: :geocode, provider: Fake, cache: :bypass, result: :ok}
    end

    test "reports a bypass for list calls" do
      assert {:ok, _} = Geocoder.call_list(@address)

      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}

      assert stop_meta == %{
               operation: :geocode_list,
               provider: Fake,
               cache: :bypass,
               result: :ok
             }
    end

    test "reports reverse geocoding" do
      assert {:ok, _} = Geocoder.call({51.0775264, 3.7073382})

      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}
      assert %{operation: :reverse_geocode, provider: Fake, result: :ok} = stop_meta
    end

    test "reports an error result" do
      assert {:error, :boom} = Geocoder.call(@address, worker_config: [provider: ErrorProvider])

      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}

      assert stop_meta == %{
               operation: :geocode,
               provider: ErrorProvider,
               cache: :miss,
               result: :error
             }
    end

    test "emits for the stream_to path" do
      Geocoder.call(@address, stream_to: self())

      assert_receive {:ok, %Geocoder.Coords{}}
      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}
      assert stop_meta == %{operation: :geocode, provider: Fake, cache: :miss, result: :ok}
    end

    test "metadata never contains the address" do
      assert {:ok, _} = Geocoder.call(@address)

      assert_receive {:telemetry, [:geocoder, :request, :start], _, start_meta}
      assert_receive {:telemetry, [:geocoder, :request, :stop], _, stop_meta}

      refute inspect(start_meta) =~ "Troy"
      refute inspect(stop_meta) =~ "Troy"
    end
  end
end
