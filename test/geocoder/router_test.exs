defmodule Geocoder.RouterTest do
  use ExUnit.Case, async: true

  alias Geocoder.Router

  @pools [[pool_name: :google, weight: 90], [pool_name: :osm, weight: 10]]

  defp router(opts), do: Router.new(:test_router, opts)

  describe "new/2" do
    test "builds a fallback router" do
      router = router(strategy: :fallback, pools: [[pool_name: :a], [pool_name: :b]])

      assert router.name == :test_router
      assert router.strategy == :fallback
      assert router.pools == [a: 1, b: 1]
    end

    test "builds a split router with its weights" do
      router = router(strategy: :split, pools: @pools)

      assert router.pools == [google: 90, osm: 10]
      assert router.total_weight == 100
      refute router.sticky
      refute router.fallback
    end

    test "rejects an unknown strategy" do
      assert_raise ArgumentError, ~r/:strategy/, fn ->
        router(strategy: :round_robin, pools: @pools)
      end
    end

    test "requires a strategy when pools are given" do
      assert_raise ArgumentError, ~r/:strategy/, fn -> router(pools: @pools) end
    end

    test "requires pools when a strategy is given" do
      assert_raise ArgumentError, ~r/:pools/, fn -> router(strategy: :fallback) end
      assert_raise ArgumentError, ~r/:pools/, fn -> router(strategy: :fallback, pools: []) end
    end

    test "requires a name for each pool" do
      assert_raise ArgumentError, ~r/:pool_name/, fn ->
        router(strategy: :fallback, pools: [[weight: 1]])
      end
    end

    test "rejects duplicate pool names" do
      assert_raise ArgumentError, ~r/more than once/, fn ->
        router(strategy: :fallback, pools: [[pool_name: :a], [pool_name: :a]])
      end
    end

    test "rejects a weight that is not a positive integer" do
      for weight <- [0, -1, 1.5, "10"] do
        assert_raise ArgumentError, ~r/:weight/, fn ->
          router(strategy: :split, pools: [[pool_name: :a, weight: weight]])
        end
      end
    end
  end

  describe "candidates/2 with the fallback strategy" do
    test "returns the pools in the order they are listed" do
      router = router(strategy: :fallback, pools: [[pool_name: :a], [pool_name: :b]])

      assert Router.candidates(router, address: "anything") == [:a, :b]
    end
  end

  describe "candidates/2 with the split strategy" do
    test "picks a single pool" do
      router = router(strategy: :split, pools: @pools)

      assert [pool] = Router.candidates(router, address: "anything")
      assert pool in [:google, :osm]
    end

    test "picks the pools in proportion to their weights" do
      :rand.seed(:exsss, {1, 2, 3})
      router = router(strategy: :split, pools: @pools)

      picks = for _ <- 1..10_000, do: hd(Router.candidates(router, address: "anything"))
      google = Enum.count(picks, &(&1 == :google))

      assert google in 8_800..9_200
    end

    test "adds the other pools in listed order with fallback: true" do
      pools = [[pool_name: :a], [pool_name: :b], [pool_name: :c]]
      router = router(strategy: :split, fallback: true, pools: pools)

      for _ <- 1..50 do
        assert [picked | rest] = Router.candidates(router, address: "anything")
        assert rest == [:a, :b, :c] -- [picked]
      end
    end
  end

  describe "candidates/2 with a sticky split" do
    setup do
      {:ok, router: router(strategy: :split, sticky: true, pools: @pools)}
    end

    test "always picks the same pool for the same address", %{router: router} do
      picks = for _ <- 1..100, do: Router.candidates(router, address: "1 Main St, Toronto")

      assert [[_pool]] = Enum.uniq(picks)
    end

    test "ignores case and surrounding spaces", %{router: router} do
      assert Router.candidates(router, address: "1 Main St, Toronto") ==
               Router.candidates(router, address: "  1 MAIN ST, toronto ")
    end

    test "always picks the same pool for the same coordinates", %{router: router} do
      picks = for _ <- 1..100, do: Router.candidates(router, latlng: {43.65, -79.38})

      assert [[_pool]] = Enum.uniq(picks)
    end

    test "spreads distinct queries in proportion to the weights", %{router: router} do
      picks = for i <- 1..10_000, do: hd(Router.candidates(router, address: "address #{i}"))
      google = Enum.count(picks, &(&1 == :google))

      assert google in 8_800..9_200
    end
  end
end
