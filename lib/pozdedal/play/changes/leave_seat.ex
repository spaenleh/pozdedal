defmodule Pozdedal.Play.Changes.LeaveSeat do
  @moduledoc "Lets a player other than the host leave a lobby."

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    seat = changeset.data

    case Pozdedal.Play.get_match(seat.match_id) do
      {:ok, %{status: :lobby, host_id: host}} when host != seat.player_id -> changeset
      {:ok, %{status: :lobby}} -> Ash.Changeset.add_error(changeset, "the host cannot leave")
      _ -> Ash.Changeset.add_error(changeset, "the game has already started")
    end
  end
end
