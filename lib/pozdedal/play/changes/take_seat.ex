defmodule Pozdedal.Play.Changes.TakeSeat do
  @moduledoc "Gives a joining player the next free seat, while the lobby is open and not full."

  use Ash.Resource.Change

  @max_seats 4

  @impl true
  def change(changeset, _opts, _context) do
    match_id = Ash.Changeset.get_attribute(changeset, :match_id)

    case Pozdedal.Play.get_match(match_id, load: [:seats]) do
      {:ok, %{status: :lobby, seats: seats}} when length(seats) < @max_seats ->
        position = seats |> Enum.map(& &1.position) |> Enum.max(fn -> -1 end)
        Ash.Changeset.force_change_attribute(changeset, :position, position + 1)

      {:ok, %{status: :lobby}} ->
        Ash.Changeset.add_error(changeset, "the table is full")

      {:ok, _match} ->
        Ash.Changeset.add_error(changeset, "the game has already started")

      {:error, _} ->
        Ash.Changeset.add_error(changeset, field: :match_id, message: "match not found")
    end
  end
end
