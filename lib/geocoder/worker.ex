defmodule Geocoder.Worker do
  @moduledoc """
  The process performing the geocoding request to a provider. Workers are used
  within a pool (using Poolboy, see `Geocoder.Supervisor`) and are called through
  `Geocoder.call/2` and `Geocoder.call_list/2`.

  The following options can be passed on each call:

    * `:timeout` - How long to wait for a free worker and then for its answer, in milliseconds.
      Defaults to 5000. The calling process exits when it elapses
    * `:stream_to` - A pid. When given, the call returns at once and the result is sent to
      that process as a message
    * `:store` - Whether to look the query up in the cache store first. Defaults to `true`
    * `:pool_name` - The pool to use. Defaults to `:geocoder_workers`
    * `:worker_config` - Overrides of the worker configuration (`:provider`, `:key`,
      `:http_client`, ...) for this call. It is merged over the configuration of the pool

  Any other option is passed on to the provider.

  See the [architecture guide](architecture.md) for what happens during a call, and the
  [custom workers guide](custom-workers.md) to use your own worker module.
  """
  use GenServer

  @default_options [
    timeout: 5000,
    stream_to: nil,
    store: true
  ]

  def geocode(params), do: dispatch(:geocode, params)

  def geocode_list(params), do: dispatch(:geocode_list, params)

  def reverse_geocode(params), do: dispatch(:reverse_geocode, params)

  def reverse_geocode_list(params), do: dispatch(:reverse_geocode_list, params)

  # A call goes to the pool it names, else through the routing of its supervisor when
  # it has one (see Geocoder.Router), else to the default pool.
  defp dispatch(function, params) do
    {pool_name, params} = Keyword.pop(params, :pool_name)
    {supervisor, params} = Keyword.pop(params, :supervisor)

    router = is_nil(pool_name) && Geocoder.Router.lookup(supervisor || Geocoder.Supervisor)

    cond do
      router ->
        Geocoder.Router.call(router, function, params)

      is_nil(pool_name) and not is_nil(supervisor) ->
        raise ArgumentError,
              "no Geocoder.Supervisor named #{inspect(supervisor)} is running with a :strategy. " <>
                "Use the :pool_name option to call the pool of a supervisor without one"

      true ->
        call_pool(pool_name, function, params)
    end
  end

  def init(conf) do
    {:ok, conf}
  end

  def start_link(conf) do
    GenServer.start_link(__MODULE__, conf)
  end

  def handle_call({function, params}, _from, conf) do
    # use to decide wether to check the Store cache or not
    use_store = params[:store]

    params = with_worker_conf(params, conf)

    {:reply, instrumented_run(function, params, use_store), conf}
  end

  def handle_cast({function, params, stream_to}, conf) do
    params = with_worker_conf(params, conf)

    Task.start_link(fn ->
      send(stream_to, instrumented_run(function, params, params[:store]))
    end)

    {:noreply, conf}
  end

  # The per-call params take precedence over what the worker was started with.
  # A per-call :worker_config is merged over the worker's one, key by key.
  defp with_worker_conf(params, conf) do
    worker_config =
      Keyword.merge(conf[:worker_config] || [], params[:worker_config] || [])

    conf
    |> Keyword.take([:store_config, :store_module])
    |> Keyword.merge(params)
    |> Keyword.put(:worker_config, worker_config)
  end

  @doc false
  # Sends the request to a worker of the pool. Exits when no worker answers in time.
  def call_pool(pool_name, name, params) do
    gen_server_options = Keyword.merge(@default_options, params)
    params_with_defaults = Keyword.drop(gen_server_options, [:timeout, :stream_to])

    function =
      case gen_server_options[:stream_to] do
        nil ->
          &GenServer.call(&1, {name, params_with_defaults}, gen_server_options[:timeout])

        stream_to ->
          &GenServer.cast(&1, {name, params_with_defaults, stream_to})
      end

    :poolboy.transaction(
      pool_name || Geocoder.Config.default_pool_name(),
      function,
      gen_server_options[:timeout]
    )
  end

  # Wraps run/3 in the [:geocoder, :request] telemetry span. See Geocoder.Telemetry
  defp instrumented_run(function, params, use_store) do
    {provider, _provider_config, _store_module, _store_name} = get_run_details(params)
    metadata = %{operation: function, provider: provider}

    :telemetry.span([:geocoder, :request], metadata, fn ->
      {result, cache} = run(function, params, use_store)

      {result, Map.merge(metadata, %{cache: cache, result: result_status(result)})}
    end)
  end

  defp result_status({:ok, _}), do: :ok
  defp result_status(_), do: :error

  # Returns {result, cache} where cache is :hit, :miss or :bypass
  defp run(function, params, use_store)

  defp run(function, params, _) when function in [:geocode_list, :reverse_geocode_list] do
    {provider, provider_config, _store_module, _store_name} = get_run_details(params)

    {apply(provider, function, [params, provider_config]), :bypass}
  end

  # when the provider is called directly and cache is not attempted
  defp run(function, params, false) do
    {provider, provider_config, store_module, store_name} = get_run_details(params)

    result =
      with {:ok, coords} <- apply(provider, function, [params, provider_config]) do
        update_details = store_module.update(store_name, coords)
        store_module.link(store_name, params, update_details)
        {:ok, coords}
      end

    {result, :bypass}
  end

  defp run(function, params, true) do
    {_provider, _provider_config, store_module, store_name} = get_run_details(params)

    case apply(store_module, function, [store_name, params]) do
      {:just, coords} ->
        {{:ok, coords}, :hit}

      :nothing ->
        {result, _cache} = run(function, params, false)
        {result, :miss}
    end
  end

  defp get_run_details(params) do
    # we want to keep any worker_config params that were not overwritten
    worker_config = Geocoder.Config.worker_config(params)
    provider = worker_config[:provider]

    store_module = params[:store_module]
    store_name = params[:store_config][:name]

    provider_config =
      Keyword.take(worker_config, [:http_client, :http_client_opts, :json_codec, :key, :data])

    {provider, provider_config, store_module, store_name}
  end
end
