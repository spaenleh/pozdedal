defmodule Pozdedal.Play.Changes.StartMatch do
  @moduledoc "Moves a lobby with 2 to 4 seated players into play."

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    match = Ash.load!(changeset.data, :seats)

    cond do
      match.status != :lobby ->
        Ash.Changeset.add_error(changeset, "the game has already started")

      length(match.seats) < 2 ->
        Ash.Changeset.add_error(changeset, "at least two players are needed")

      true ->
        Ash.Changeset.force_change_attribute(changeset, :status, :playing)
    end
  end
end
