defmodule Solid.MixProject do
  use Mix.Project

  @source_url "https://github.com/edgurgel/solid"
  @version "1.5.2"

  def project do
    [
      app: :solid,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      # Laws need consolidated protocols, so they run in their own :laws env
      consolidate_protocols: Mix.env() != :test,
      test_paths: test_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      name: "solid",
      package: package(),
      docs: docs(),
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:decimal, "~> 3.0 and >= 3.2.1"},
      {:date_time_parser, "~> 1.2"},
      {:benchee, "~> 1.3", only: :dev},
      {:dialyxir, "~> 1.0", only: :dev, runtime: false},
      {:ex_doc, "~> 0.40.3", only: :dev, runtime: false},
      {:ex_fuzz, "~> 0.2.1", only: [:dev, :test]},
      {:jason, "~> 1.0", only: [:dev, :test]},
      {:lynx, "~> 0.3", only: :laws},
      {:mix_test_watch, "~> 1.3", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      description: "Liquid Template engine",
      maintainers: ["Eduardo Gurgel Pinho"],
      licenses: ["MIT"],
      links: %{"Github" => @source_url}
    ]
  end

  defp docs do
    [
      extras: [
        "CONTRIBUTING.md": [title: "Contributing"],
        "LICENSE.md": [title: "License"],
        "README.md": [title: "Overview"]
      ],
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      formatters: ["html", "markdown"]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(:laws), do: ["lib", "laws/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Lynx laws: `MIX_ENV=laws mix test`
  defp test_paths(:laws), do: ["laws"]
  defp test_paths(_), do: ["test"]
end
