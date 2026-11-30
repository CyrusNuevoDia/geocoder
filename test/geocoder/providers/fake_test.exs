defmodule Geocoder.Providers.FakeTest do
  use ExUnit.Case, async: true

  import Geocoder.Support.Helpers

  alias Geocoder.Providers.Fake

  @config [data: fake_data_cache()]

  describe "when the address or coordinates are known" do
    test "geocode/2 returns the coords" do
      assert {:ok, coords} = Fake.geocode([address: "1991 15th Street, Troy, NY 12180"], @config)
      assert_new_york(coords)
    end

    test "geocode_list/2 returns a list of coords" do
      assert {:ok, [coords]} =
               Fake.geocode_list([address: "1991 15th Street, Troy, NY 12180"], @config)

      assert_new_york(coords)
    end
  end

  describe "when nothing is found" do
    test "geocode/2 returns an error" do
      assert {:error, nil} = Fake.geocode([address: "nowhere to be found"], @config)
    end

    test "reverse_geocode/2 returns an error" do
      assert {:error, nil} = Fake.reverse_geocode([latlng: {0.123, 0.456}], @config)
    end

    test "geocode_list/2 returns an empty list" do
      assert {:ok, []} = Fake.geocode_list([address: "nowhere to be found"], @config)
    end

    test "reverse_geocode_list/2 returns an empty list" do
      assert {:ok, []} = Fake.reverse_geocode_list([latlng: {0.123, 0.456}], @config)
    end
  end
end
