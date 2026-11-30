defmodule Geocoder.Supervisor do
  @moduledoc """
  Supervisor for the Geocoder Worker pool and Geocoder Store. See `Geocoder.Config` for details
  on the configurations and the possible values

  ### Configuration Example to use a different provider (google)

  ```elixir
  {Geocoder.Supervisor, worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "some_api_key"]}
  ```

  ### Configuration Example to use a different HttpClient

  ```elixir
  {Geocoder.Supervisor, worker_config: [http_client: MyApp.MyClient, http_client_opts: [timeout: 1]]}
  ```

  ### Starting more than one

  The supervisor registers itself as `Geocoder.Supervisor` unless you give it a `:name`. To run
  several of them, give each one its own `:name`, `:pool_name` and store name:

  ```elixir
  children = [
    {Geocoder.Supervisor, name: :geocoder_osm, pool_name: :osm, store_config: [name: :osm_store]},
    {Geocoder.Supervisor,
     name: :geocoder_google,
     pool_name: :google,
     store_config: [name: :google_store],
     worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "some_api_key"]}
  ]
  ```

  and pick the pool on each call with `Geocoder.call("Toronto, ON", pool_name: :google)`.

  ### Routing calls over several pools

  With a `:strategy` and a list of `:pools`, a single supervisor starts all the pools and
  routes `Geocoder.call/2` and `Geocoder.call_list/2` over them:

  ```elixir
  # try google first, then osm when it fails
  {Geocoder.Supervisor,
   strategy: :fallback,
   pools: [
     [pool_name: :google, worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "..."]],
     [pool_name: :osm]
   ]}

  # send 90% of the calls to google and 10% to osm
  {Geocoder.Supervisor,
   strategy: :split,
   pools: [
     [pool_name: :google, weight: 90, worker_config: [provider: Geocoder.Providers.GoogleMaps, key: "..."]],
     [pool_name: :osm, weight: 10]
   ]}
  ```

  The options are:

    * `:strategy` - `:fallback` or `:split`
    * `:pools` - a list of pools. Each one is a keyword list with a `:pool_name`, a `:weight`
      for the `:split` strategy (a positive integer, 1 by default), and any of `:pool_config`,
      `:store_config`, `:store_module` and `:worker_config`
    * `:sticky` - with the `:split` strategy, `true` always sends the same query to the same
      pool. Defaults to `false`, a random pick for each call
    * `:fallback` - with the `:split` strategy, `true` tries the other pools when the picked
      one fails. Defaults to `false`
    * `:pool_config`, `:store_config`, `:store_module`, `:worker_config` - defaults for every pool

  The supervisor raises an `ArgumentError` when these options are invalid.

  See the guides on [falling back to another provider](fallback-provider.md) and
  [splitting traffic](traffic-split.md), and `Geocoder.Router` for how it works.
  """

  use Supervisor

  alias Geocoder.Config
  alias Geocoder.Router

  @doc """
  Returns the child specification. Its `:id` is the `:name` option, so several
  supervisors with different names can be children of the same supervisor.
  """
  @spec child_spec(Keyword.t()) :: Supervisor.child_spec()
  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  @spec start_link(Keyword.t()) :: Supervisor.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)

    Supervisor.start_link(__MODULE__, {name, opts}, name: name)
  end

  @impl Supervisor
  def init({name, opts}) do
    children =
      if Keyword.has_key?(opts, :pools) or Keyword.has_key?(opts, :strategy) do
        routed_children(name, opts)
      else
        pool_children(opts)
      end

    Supervisor.init(children, strategy: :one_for_one)
  end

  # One pool of workers and its store
  defp pool_children(opts) do
    config = Config.all(opts)

    [
      :poolboy.child_spec(
        config[:pool_name],
        config[:pool_config],
        config
      ),
      {config[:store_module], config[:store_config]}
    ]
  end

  # One supervisor per pool, then what the routing needs. The route is published last,
  # once the pools are running.
  defp routed_children(name, opts) do
    router = Router.new(name, opts)

    pools = Enum.map(opts[:pools], &{__MODULE__, pool_opts(name, opts, &1)})

    pools ++
      [
        {Task.Supervisor, name: router.task_supervisor},
        {Router.Registrar, router}
      ]
  end

  # The options of the supervisor of one pool: the top level options are defaults
  # for every pool
  defp pool_opts(name, opts, pool) do
    pool_name = pool[:pool_name]

    store_config =
      [name: :"#{pool_name}_store"]
      |> Keyword.merge(Keyword.delete(opts[:store_config] || [], :name))
      |> Keyword.merge(pool[:store_config] || [])

    [
      name: :"#{name}.#{pool_name}",
      pool_name: pool_name,
      pool_config: Keyword.merge(opts[:pool_config] || [], pool[:pool_config] || []),
      store_module: pool[:store_module] || Config.store_module(opts),
      store_config: store_config,
      worker_config: Keyword.merge(opts[:worker_config] || [], pool[:worker_config] || [])
    ]
  end
end
