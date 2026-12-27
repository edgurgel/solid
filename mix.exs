defmodule Solid.MixProject do
  use Mix.Project

  @source_url "https://github.com/edgurgel/solid"
  @version "1.5.4"

  def project do
    [
      app: :solid,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      consolidate_protocols: Mix.env() != :test,
      start_permanent: Mix.env() == :prod,
      name: "solid",
      package: package(),
      docs: docs(),
      deps: deps(),
      aliases: aliases()
    ]
  end

  # Aliases only apply in this project, so they are not shipped to users
  defp aliases do
    ["golden.update": ["run --no-start test/golden_liquid/update.exs"]]
  end

  def application do
    [
      extra_applications: [:logger, :crypto]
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
  defp elixirc_paths(_), do: ["lib"]
end
