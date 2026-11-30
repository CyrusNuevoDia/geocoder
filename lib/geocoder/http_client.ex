defmodule Geocoder.HttpClient do
  @moduledoc """
  Specifies expected behaviour of an HTTP client.

  Geocoder allows you to use your HTTP client of choice, provided that
  it can be coerced into complying with this module's specification.

  The default client is `Geocoder.HttpClient.Httpoison`. The clients are
  optional dependencies, so add the one you use to your `mix.exs` file:

  | Client | Dependency |
  |---|---|
  | `Geocoder.HttpClient.Httpoison` | `{:httpoison, "~> 2.1 or ~> 3.0"}` |
  | `Geocoder.HttpClient.Req` | `{:req, "~> 0.7"}` |
  | `Geocoder.HttpClient.Hackney` | `{:hackney, "~> 4.0"}` |

  and select it with the `:http_client` option:

  ```elixir
  {Geocoder.Supervisor, worker_config: [http_client: Geocoder.HttpClient.Req]}
  ```

  See the [HTTP clients guide](http-clients.md) for the options of each client
  and a complete example of a custom one.

  When conforming your selected HTTP Client take note of a few things:

    - The module name doesn't need to follow the same styling as this module it
      is simply your own 'HTTP Client', i.e. `MyApp.HttpClient`

    - The request function must accept the methods as described in the
      `c:request/2` callback, you can however set these as optional,
      i.e. `config \\ []`

    - You will need to manage the body encoding and decoding properly
      by using the the config[:json_codec] to keep it flexible

    - You will need to manage the query_params encoding if needed. This depends
      the internal client support for this

    - Ensure the call to your chosen HTTP Client is correct and the return is
      in the same format as defined in the `c:request/2` callback
  """

  @type http_method :: :get | :post | :put | :delete | :options | :head

  @type request :: %{
          :method => http_method(),
          :url => binary(),
          optional(:body) => binary() | nil,
          optional(:headers) => [{binary, binary}, ...] | [],
          optional(:query_params) => map()
        }

  @type option ::
          {:json_codec, atom()}
          | {:http_client, atom()}
          | {:http_client_opts, term()}

  @type config :: [option()]

  @callback request(
              request(),
              config()
            ) ::
              {:ok, %{status_code: pos_integer, headers: any}}
              | {:ok, %{status_code: pos_integer, headers: any, body: any()}}
              | {:error, any}
end
