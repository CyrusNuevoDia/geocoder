defmodule Geocoder.Request do
  @moduledoc """
  This is the actual request logic to abstract a client implementation and use supported clients specified
  for all providers in a uniform way.

  Common logic (retry, etc) to clients should be added here. Otherwise let the client implement their own specific
  needs
  """

  alias Geocoder.Request.HttpClient

  @spec request(HttpClient.request(), HttpClient.config()) ::
          {:ok, %{status_code: pos_integer, headers: any}}
          | {:ok, %{status_code: pos_integer, headers: any, body: binary}}
          | {:error, any}
  def request(request, config \\ []) do
    http_client = config[:http_client]

    metadata = %{
      http_client: http_client,
      method: request[:method],
      url: strip_query(request[:url])
    }

    :telemetry.span([:geocoder, :http, :request], metadata, fn ->
      result = http_client.request(request, config)

      {result, Map.merge(metadata, stop_metadata(result))}
    end)
  end

  # Query strings can carry the address looked up and the provider key
  defp strip_query(url) when is_binary(url), do: url |> String.split("?", parts: 2) |> hd()
  defp strip_query(url), do: url

  defp stop_metadata({:ok, %{status_code: status_code}}), do: %{status_code: status_code}
  defp stop_metadata({:error, error}), do: %{error: error}
  defp stop_metadata(_), do: %{}
end
