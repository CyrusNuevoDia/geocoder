defmodule Geocoder.SupervisorTest do
  # Starts named supervisors, pools and stores
  use ExUnit.Case, async: false

  import Geocoder.Support.Helpers

  alias Geocoder.Providers.Fake

  @address "1991 15th Street, Troy, NY 12180"

  defmodule KeyProvider do
    # Returns the config it was given, to see what a worker resolves
    def geocode(_params, config), do: {:error, Keyword.take(config, [:key, :http_client])}
  end

  test "registers as Geocoder.Supervisor by default" do
    pid = start_supervised!({Geocoder.Supervisor, provider_test_config("fake", "NO_API_KEY")})

    assert Process.whereis(Geocoder.Supervisor) == pid
  end

  test "can be started several times with different names" do
    worker_config = [provider: Fake, data: fake_data_cache()]

    first =
      start_supervised!(
        {Geocoder.Supervisor,
         name: :geocoder_first,
         pool_name: :first_pool,
         store_config: [name: :first_store],
         worker_config: worker_config}
      )

    second =
      start_supervised!(
        {Geocoder.Supervisor,
         name: :geocoder_second,
         pool_name: :second_pool,
         store_config: [name: :second_store],
         worker_config: worker_config}
      )

    assert Process.whereis(:geocoder_first) == first
    assert Process.whereis(:geocoder_second) == second

    assert {:ok, coords} = Geocoder.call(@address, pool_name: :first_pool)
    assert_new_york(coords)

    assert {:ok, coords} = Geocoder.call(@address, pool_name: :second_pool)
    assert_new_york(coords)
  end

  describe "per-call worker_config" do
    setup do
      start_supervised!(
        {Geocoder.Supervisor,
         worker_config: [
           provider: Fake,
           data: fake_data_cache(),
           key: "POOL_KEY",
           http_client: Geocoder.HttpClientMock
         ]}
      )

      :ok
    end

    test "keeps the worker_config of the pool for the keys it does not override" do
      assert {:error, config} = Geocoder.call(@address, worker_config: [provider: KeyProvider])

      assert config == [key: "POOL_KEY", http_client: Geocoder.HttpClientMock]
    end

    test "overrides the worker_config of the pool" do
      assert {:error, config} =
               Geocoder.call(@address, worker_config: [provider: KeyProvider, key: "CALL_KEY"])

      assert config[:key] == "CALL_KEY"
      assert config[:http_client] == Geocoder.HttpClientMock
    end
  end
end
