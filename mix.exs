defmodule Geocoder.Mixfile do
  use Mix.Project

  @source_url "https://github.com/CyrusNuevoDia/geocoder"
  @version "2.4.0"

  def project do
    [
      app: :geocoder,
      version: @version,
      elixir: "~> 1.17",
      otp: "~> 27",
      elixirc_paths: elixirc_paths(Mix.env()),
      build_embedded: Mix.env() == :prod,
      start_permanent: Mix.env() == :prod,
      test_coverage: [tool: ExCoveralls],
      package: package(),
      deps: deps(),
      aliases: aliases(),
      docs: docs()
    ]
  end

  def cli do
    [
      preferred_envs: [
        precommit: :test,
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test
      ]
    ]
  end

  def package do
    [
      description: "A simple, efficient geocoder/reverse geocoder with a built-in cache.",
      licenses: ["MIT"],
      maintainers: ["Cyrus Nouroozi", "Arjan Scherpenisse", "Michael Bianco", "epinault"],
      links: %{
        "Changelog" => "https://github.com/CyrusNuevoDia/geocoder/releases",
        "GitHub" => @source_url
      }
    ]
  end

  # `mix precommit` runs the same checks as CI.
  defp aliases do
    [
      precommit: [
        "deps.unlock --check-unused",
        "compile --warnings-as-errors",
        "format --check-formatted",
        "credo --strict",
        "test"
      ]
    ]
  end

  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:httpoison, "~> 2.1 or ~> 3.0", optional: true},
      {:jason, "~> 1.2", optional: true},
      {:jsx, "~> 2.8 or ~> 3.0", optional: true},
      {:req, "~> 0.6.1 or ~> 0.7", optional: true},
      {:towel, "~> 0.2.2"},
      {:poolboy, "~> 1.5"},
      {:geohash, "~> 1.2"},
      {:telemetry, "~> 1.0"},
      {:ex_doc, ">= 0.0.0", only: :dev, runtime: false},
      {:hammox, "~> 1.0", only: :test},
      {:plug, "~> 1.0", only: :test},
      {:excoveralls, "~> 0.14", only: :test}
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp docs do
    [
      extras: [
        "README.md": [title: "Overview"],
        "guides/architecture.md": [title: "Architecture"],
        "guides/http-clients.md": [title: "HTTP clients"],
        "guides/multiple-pools.md": [title: "Multiple pools"],
        "guides/fallback-provider.md": [title: "Falling back to another provider"],
        "guides/traffic-split.md": [title: "Splitting traffic between providers"],
        "guides/custom-workers.md": [title: "Custom workers"],
        "CHANGELOG.md": [title: "Changelog"],
        "CODE_OF_CONDUCT.md": [title: "Code of Conduct"],
        "LICENSE.md": [title: "License"]
      ],
      groups_for_extras: [
        Guides: ~r/guides\//
      ],
      groups_for_modules: [
        Providers: ~r/^Geocoder.Providers/,
        Structs: [Geocoder.Bounds, Geocoder.Coords, Geocoder.Location]
      ],
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      homepage_url: @source_url,
      formatters: ["html"]
    ]
  end
end
