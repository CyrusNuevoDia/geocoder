# HTTP clients

Providers never call an HTTP library directly. They go through the
`Geocoder.HttpClient` behaviour, and you choose the implementation with the
`:http_client` option:

| Client | Module | Dependency to add |
|---|---|---|
| HTTPoison (default) | `Geocoder.HttpClient.Httpoison` | `{:httpoison, "~> 2.1 or ~> 3.0"}` |
| Req | `Geocoder.HttpClient.Req` | `{:req, "~> 0.7"}` |
| Hackney | `Geocoder.HttpClient.Hackney` | `{:hackney, "~> 4.0"}` |

These libraries are optional dependencies of Geocoder: only the one you use has
to be in your `mix.exs`.

## Using Req

1. Add Req to your dependencies. You do not need `httpoison`.

   ```elixir
   def deps do
     [
       {:geocoder, "~> 2.4"},
       {:req, "~> 0.7"},
       {:jason, "~> 1.2"}
     ]
   end
   ```

2. Select the client where you start the supervisor.

   ```elixir
   children = [
     {Geocoder.Supervisor, worker_config: [http_client: Geocoder.HttpClient.Req]}
   ]
   ```

3. Use Geocoder as usual.

   ```elixir
   {:ok, coords} = Geocoder.call("Toronto, ON")
   ```

To use Req for one call only, when both libraries are installed:

```elixir
Geocoder.call("Toronto, ON", worker_config: [http_client: Geocoder.HttpClient.Req])
```

### Req options

`http_client_opts` is passed to `Req.request/1`, so any Req option works:

```elixir
{Geocoder.Supervisor,
 worker_config: [
   http_client: Geocoder.HttpClient.Req,
   http_client_opts: [
     receive_timeout: 4_000,
     retry: :transient,
     max_retries: 2,
     connect_options: [proxy: {:http, "proxy.internal", 3128, []}]
   ]
 ]}
```

`Geocoder.HttpClient.Req` differs from plain Req in three ways:

* **Retries are off.** Req retries failed requests with a growing delay, which
  can easily take longer than the `:timeout` of `Geocoder.call/2` (5 seconds by
  default). Set `:retry` as above to turn them on, and keep the total under
  that timeout.
* **The body is decoded by Geocoder**, with the configured `:json_codec`, so
  `decode_body` is off.
* **`recv_timeout` is accepted** and passed to Req as `receive_timeout`. It is
  the name used by Geocoder's default options, `[recv_timeout: 30_000]`.

Setting `http_client_opts` replaces those default options, so the example above
has a 4 second receive timeout, and one without `receive_timeout` would get
Req's own default of 15 seconds.

Req follows redirects, which the other two clients do not.

## Using HTTPoison

HTTPoison is the default. Add it to your dependencies and you are done:

```elixir
{:httpoison, "~> 2.1 or ~> 3.0"}
```

`http_client_opts` takes the options of `HTTPoison.request/5`, for example a
proxy:

```elixir
{Geocoder.Supervisor,
 worker_config: [
   http_client_opts: [
     recv_timeout: 4_000,
     proxy: "my.proxy.server:3128",
     proxy_auth: {"username", "password"}
   ]
 ]}
```

## Using Hackney

```elixir
{Geocoder.Supervisor, worker_config: [http_client: Geocoder.HttpClient.Hackney]}
```

`http_client_opts` takes the options of `:hackney.request/5`.

## Writing your own client

Implement `Geocoder.HttpClient`. The client receives a request map and the
provider configuration, and returns the status, headers and **decoded** body:

```elixir
defmodule MyApp.GeocoderHttpClient do
  @behaviour Geocoder.HttpClient

  @impl true
  def request(%{method: :get, url: url, query_params: params} = request, config) do
    headers = request[:headers] || []
    url = url <> "?" <> URI.encode_query(params)

    case MyApp.Http.get(url, headers, config[:http_client_opts]) do
      {:ok, %{status: 200, headers: headers, body: body}} ->
        {:ok, %{status_code: 200, headers: headers, body: config[:json_codec].decode!(body)}}

      {:ok, %{status: status, headers: headers, body: body}} ->
        {:ok, %{status_code: status, headers: headers, body: body}}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
```

```elixir
{Geocoder.Supervisor, worker_config: [http_client: MyApp.GeocoderHttpClient]}
```

Decode the body only for a 200 response, as the built-in clients do: error
responses are often not JSON.

Whatever the client, each request emits the `[:geocoder, :http, :request, ...]`
telemetry events described in `Geocoder.Telemetry`.
