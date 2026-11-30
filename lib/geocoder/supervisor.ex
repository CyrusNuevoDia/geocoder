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
  """

  use Supervisor

  alias Geocoder.Config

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

    Supervisor.start_link(__MODULE__, opts, name: name)
  end

  @impl Supervisor
  def init(opts) do
    config = Config.all(opts)

    children = [
      :poolboy.child_spec(
        config[:pool_name],
        config[:pool_config],
        config
      ),
      {config[:store_module], config[:store_config]}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
