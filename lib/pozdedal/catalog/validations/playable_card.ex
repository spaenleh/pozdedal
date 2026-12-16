defmodule Pozdedal.Catalog.Validations.PlayableCard do
  @moduledoc "Rows and treasures must describe a valid engine card."

  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    rows = Ash.Changeset.get_attribute(changeset, :rows)
    treasures = Ash.Changeset.get_attribute(changeset, :treasures)

    case Pozdedal.Engine.Card.from_rows(:check, rows || [], treasures || []) do
      {:ok, _} -> :ok
      {:error, message} -> {:error, field: :rows, message: message}
    end
  end
end
