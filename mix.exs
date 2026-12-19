defmodule Schemaloom.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :schemaloom,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      escript: escript(),
      description:
        "Local-first SQLite visual studio, ER graph explorer, column profiler, and schema migration designer built in Elixir."
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {Schemaloom.Application, []}
    ]
  end

  defp deps do
    []
  end

  defp escript do
    [
      main_module: Schemaloom.CLI,
      name: "schemaloom"
    ]
  end
end
