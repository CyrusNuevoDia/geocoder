defmodule Geocoder.HttpClient.ReqTest do
  use ExUnit.Case, async: true

  alias Geocoder.HttpClient.Req, as: ReqClient

  @request %{method: :get, url: "https://example.com/api", query_params: %{}}

  defp config(plug, opts \\ []) do
    [http_client_opts: [plug: plug] ++ opts, json_codec: Jason]
  end

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, body)
  end

  describe "request/2" do
    test "decodes a 200 body with the configured json codec" do
      plug = fn conn -> json(conn, 200, ~s({"lat": 40.7128, "lon": -74.0060})) end

      assert {:ok, %{status_code: 200, body: body, headers: headers}} =
               ReqClient.request(@request, config(plug))

      assert body == %{"lat" => 40.7128, "lon" => -74.0060}
      assert {"content-type", "application/json; charset=utf-8"} in headers
    end

    test "sends the method, url, query params and headers" do
      test_pid = self()

      plug = fn conn ->
        send(test_pid, {:conn, conn})
        json(conn, 200, ~s({"results": []}))
      end

      request = %{
        method: :post,
        url: "https://api.example.com/geocode",
        query_params: %{q: "New York", limit: 1},
        headers: [{"authorization", "Bearer token123"}]
      }

      assert {:ok, %{status_code: 200, body: %{"results" => []}}} =
               ReqClient.request(request, config(plug))

      assert_received {:conn, conn}
      assert conn.method == "POST"
      assert conn.host == "api.example.com"
      assert conn.request_path == "/geocode"
      assert URI.decode_query(conn.query_string) == %{"q" => "New York", "limit" => "1"}
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer token123"]
    end

    test "returns the raw body for non-200 responses without decoding" do
      plug = fn conn -> json(conn, 429, ~s({"error": "Too Many Requests"})) end

      assert {:ok, %{status_code: 429, body: ~s({"error": "Too Many Requests"}), headers: _}} =
               ReqClient.request(@request, config(plug))
    end

    test "raises on malformed JSON in a 200 response" do
      plug = fn conn -> json(conn, 200, "invalid json{") end

      assert_raise Jason.DecodeError, fn -> ReqClient.request(@request, config(plug)) end
    end

    test "returns an error tuple on transport errors" do
      plug = fn conn -> Req.Test.transport_error(conn, :timeout) end

      assert {:error, %Req.TransportError{reason: :timeout}} =
               ReqClient.request(@request, config(plug))
    end

    test "does not retry by default" do
      test_pid = self()

      plug = fn conn ->
        send(test_pid, :called)
        Plug.Conn.send_resp(conn, 503, "Service Unavailable")
      end

      assert {:ok, %{status_code: 503, body: "Service Unavailable"}} =
               ReqClient.request(@request, config(plug))

      assert_received :called
      refute_received :called
    end

    test "lets http_client_opts override the defaults" do
      test_pid = self()

      plug = fn conn ->
        send(test_pid, :called)
        Plug.Conn.send_resp(conn, 503, "Service Unavailable")
      end

      opts = [retry: :transient, max_retries: 1, retry_delay: 0, retry_log_level: false]

      assert {:ok, %{status_code: 503}} = ReqClient.request(@request, config(plug, opts))

      assert_received :called
      assert_received :called
      refute_received :called
    end

    test "accepts the HTTPoison-style recv_timeout option from the default config" do
      plug = fn conn -> json(conn, 200, "{}") end

      assert {:ok, %{status_code: 200, body: %{}}} =
               ReqClient.request(@request, config(plug, recv_timeout: 30_000))
    end
  end
end
