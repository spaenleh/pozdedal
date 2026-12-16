defmodule Pozdedal.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :pozdedal

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    seed()
  end

  @doc "Imports the original card set unless it is already there."
  def seed do
    load_app()
    {:ok, _} = Application.ensure_all_started(:ash)

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Pozdedal.Repo, fn _repo ->
        case Pozdedal.Catalog.get_card_set_by_name("Original") do
          {:ok, _set} ->
            :ok

          {:error, _} ->
            path = Pozdedal.Engine.CardSetFile.original_path()
            {:ok, _set} = Pozdedal.Catalog.import_file(path)
        end
      end)
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
