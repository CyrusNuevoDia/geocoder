defmodule Geocoder.HttpClient.Req do
  @moduledoc """
  Req client. See `Req.new/1` for the options that can be passed in the
  `http_client_opts`.

  Make sure to add the dependency to your `mix.exs` file

  ```
  {:req, "~> 0.7"},
  ```

  and select the client in the worker configuration

  ```
  {Geocoder.Supervisor, worker_config: [http_client: Geocoder.HttpClient.Req]}
  ```

  A few things differ from plain Req so that this client behaves like the
  other ones:

    - The response body is decoded with `config[:json_codec]`, so Req's own
      body decoding is turned off (`decode_body: false`)

    - Retries are turned off (`retry: false`). Req's default retries with
      backoff can outlast the `:timeout` of a `Geocoder.call/2`. Pass `:retry`
      in the `http_client_opts` to turn them back on

    - The `recv_timeout` option (the default `http_client_opts` of Geocoder) is
      passed to Req as `receive_timeout`

  Any other option is passed to Req as is.
  """
  @behaviour Geocoder.HttpClient

  if Code.ensure_loaded?(Req) do
    @default_opts [decode_body: false, retry: false]

    def request(%{method: method, url: url, query_params: params} = request, config \\ []) do
      json_codec = config[:json_codec]

      opts =
        @default_opts
        |> Keyword.merge(translate_opts(config[:http_client_opts] || []))
        |> Keyword.merge(
          method: method,
          url: url,
          params: Map.to_list(params),
          headers: request[:headers] || []
        )

      case Req.request(opts) do
        {:ok, %Req.Response{status: 200, body: body, headers: headers}} ->
          {:ok, %{status_code: 200, body: decode(body, json_codec), headers: to_list(headers)}}

        {:ok, %Req.Response{status: code, body: body, headers: headers}} ->
          {:ok, %{status_code: code, body: body, headers: to_list(headers)}}

        {:error, error} ->
          {:error, error}
      end
    end

    defp translate_opts(opts) do
      case Keyword.pop(opts, :recv_timeout) do
        {nil, opts} -> opts
        {timeout, opts} -> Keyword.put_new(opts, :receive_timeout, timeout)
      end
    end

    # The body is already decoded when the user turns `decode_body` back on
    defp decode(body, json_codec) when is_binary(body), do: json_codec.decode!(body)
    defp decode(body, _json_codec), do: body

    defp to_list(headers) do
      for {name, values} <- headers, value <- List.wrap(values), do: {name, value}
    end
  end
end
