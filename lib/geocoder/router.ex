defmodule Geocoder.Router do
  @moduledoc """
  Routes the calls of a `Geocoder.Supervisor` started with a `:strategy` over its `:pools`.

  You do not use this module directly: the routing is set up by the options of
  `Geocoder.Supervisor`, and `Geocoder.call/2` and `Geocoder.call_list/2` go through it.

  There are two strategies:

    * `:fallback` - the pools are tried in the order they are listed, until one answers
    * `:split` - a pool is picked for each call according to the weights of the pools

  ## How it works

  When the supervisor starts, the route (the strategy and the names and weights of the
  pools) is stored in a `:persistent_term` under the name of the supervisor, and removed
  when the supervisor stops. A call looks the route up from the calling process, which
  costs no message, then tries the pools one after the other in that same process.

  A pool fails when it returns anything but `{:ok, result}`, when it does not answer within
  the `:timeout` of the call (`{:error, :timeout}`), or when it is not running
  (`{:error, :noproc}`). The next pool, if there is one, is then tried. The result of the
  call is the first success, or the error of the last pool that was tried.

  Each routed call emits the `[:geocoder, :route, ...]` telemetry events, see `Geocoder.Telemetry`.
  """

  @enforce_keys [:name, :strategy, :pools, :total_weight, :task_supervisor]
  defstruct [
    :name,
    :strategy,
    :pools,
    :total_weight,
    :task_supervisor,
    sticky: false,
    fallback: false
  ]

  @type t :: %__MODULE__{
          name: atom(),
          strategy: :fallback | :split,
          pools: [{atom(), pos_integer()}],
          total_weight: pos_integer(),
          task_supervisor: atom(),
          sticky: boolean(),
          fallback: boolean()
        }

  @strategies [:fallback, :split]

  defmodule Registrar do
    @moduledoc false
    # Publishes the route while the supervisor runs, and removes it when it stops.
    use GenServer

    def start_link(router), do: GenServer.start_link(__MODULE__, router)

    @impl true
    def init(router) do
      Process.flag(:trap_exit, true)
      :persistent_term.put({Geocoder.Router, router.name}, router)

      {:ok, router}
    end

    @impl true
    def terminate(_reason, router) do
      :persistent_term.erase({Geocoder.Router, router.name})
    end
  end

  @doc """
  Builds the route of the supervisor `name` from its options.

  Raises an `ArgumentError` when the `:strategy` or the `:pools` are invalid.
  """
  @spec new(atom(), keyword()) :: t()
  def new(name, opts) do
    strategy = validate_strategy!(opts[:strategy])
    pools = validate_pools!(opts[:pools])

    %__MODULE__{
      name: name,
      strategy: strategy,
      pools: pools,
      total_weight: pools |> Keyword.values() |> Enum.sum(),
      task_supervisor: task_supervisor(name),
      sticky: opts[:sticky] == true,
      fallback: opts[:fallback] == true
    }
  end

  @doc """
  Returns the route of the supervisor `name`, or `nil` when it has none.
  """
  @spec lookup(atom()) :: t() | nil
  def lookup(name), do: :persistent_term.get({__MODULE__, name}, nil)

  @doc """
  The name of the `Task.Supervisor` running the `:stream_to` calls of the supervisor `name`.
  """
  @spec task_supervisor(atom()) :: atom()
  def task_supervisor(name), do: :"#{name}.TaskSupervisor"

  @doc """
  Returns the names of the pools to try for a call, in order.
  """
  @spec candidates(t(), keyword()) :: [atom()]
  def candidates(%__MODULE__{strategy: :fallback, pools: pools}, _params), do: Keyword.keys(pools)

  def candidates(%__MODULE__{strategy: :split} = router, params) do
    picked = pick(router.pools, position(router, params))

    if router.fallback do
      [picked | Keyword.keys(router.pools) -- [picked]]
    else
      [picked]
    end
  end

  @doc """
  Runs `operation` through the pools of the route, see the module documentation.

  With the `:stream_to` option, returns `:ok` and sends the result to that process.
  """
  @spec call(t(), atom(), keyword()) :: {:ok, term()} | {:error, term()} | :ok
  def call(%__MODULE__{} = router, operation, params) do
    case Keyword.pop(params, :stream_to) do
      {nil, params} ->
        run(router, operation, params)

      {stream_to, params} ->
        {:ok, _pid} =
          Task.Supervisor.start_child(router.task_supervisor, fn ->
            send(stream_to, run(router, operation, params))
          end)

        :ok
    end
  end

  defp run(router, operation, params) do
    metadata = %{supervisor: router.name, strategy: router.strategy, operation: operation}

    :telemetry.span([:geocoder, :route], metadata, fn ->
      {result, attempts} = attempt(candidates(router, params), operation, params, [])

      stop_metadata =
        Map.merge(metadata, %{
          pool: List.last(attempts),
          attempts: attempts,
          result: result_status(result)
        })

      {result, stop_metadata}
    end)
  end

  defp attempt([pool | rest], operation, params, tried) do
    tried = tried ++ [pool]

    case try_pool(pool, operation, params) do
      {:ok, _} = result -> {result, tried}
      error when rest == [] -> {error, tried}
      _error -> attempt(rest, operation, params, tried)
    end
  end

  defp try_pool(pool, operation, params) do
    Geocoder.Worker.call_pool(pool, operation, params)
  catch
    :exit, {:timeout, _} -> {:error, :timeout}
    :exit, {:noproc, _} -> {:error, :noproc}
  end

  defp result_status({:ok, _}), do: :ok
  defp result_status(_), do: :error

  # A number from 0 to total_weight - 1: random, or derived from the query when sticky
  defp position(%__MODULE__{sticky: true, total_weight: total}, params) do
    :erlang.phash2(query_key(params), total)
  end

  defp position(%__MODULE__{total_weight: total}, _params), do: :rand.uniform(total) - 1

  defp query_key(params) do
    case params[:address] do
      address when is_binary(address) -> address |> String.trim() |> String.downcase()
      _ -> params[:latlng]
    end
  end

  defp pick([{name, weight} | _rest], position) when position < weight, do: name
  defp pick([{_name, weight} | rest], position), do: pick(rest, position - weight)

  defp validate_strategy!(strategy) when strategy in @strategies, do: strategy

  defp validate_strategy!(strategy) do
    raise ArgumentError,
          "expected :strategy to be one of #{inspect(@strategies)} when :pools is given, " <>
            "got: #{inspect(strategy)}"
  end

  defp validate_pools!([_ | _] = pools) do
    pools = Enum.map(pools, &validate_pool!/1)
    names = Keyword.keys(pools)

    case names -- Enum.uniq(names) do
      [] ->
        pools

      duplicates ->
        raise ArgumentError,
              "pool names are listed more than once in :pools: #{inspect(Enum.uniq(duplicates))}"
    end
  end

  defp validate_pools!(pools) do
    raise ArgumentError,
          "expected :pools to be a non-empty list of pool options when :strategy is given, " <>
            "got: #{inspect(pools)}"
  end

  defp validate_pool!(pool) do
    name = Keyword.keyword?(pool) && pool[:pool_name]

    if !is_atom(name) or is_nil(name) or is_boolean(name) do
      raise ArgumentError,
            "expected each pool in :pools to be a keyword list with a :pool_name atom, " <>
              "got: #{inspect(pool)}"
    end

    {name, validate_weight!(name, Keyword.get(pool, :weight, 1))}
  end

  defp validate_weight!(_name, weight) when is_integer(weight) and weight > 0, do: weight

  defp validate_weight!(name, weight) do
    raise ArgumentError,
          "expected the :weight of pool #{inspect(name)} to be a positive integer, " <>
            "got: #{inspect(weight)}"
  end
end
