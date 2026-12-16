defmodule Pozdedal.Play.Changes.OpenMatch do
  @moduledoc """
  Fills a new match: invite code, shuffle seed, a copy of the card set's
  cards, and the host's seat.
  """

  use Ash.Resource.Change

  import Bitwise, only: [<<<: 2]

  alias Pozdedal.Catalog

  # No 0/O or 1/I, so codes read out loud or copied by hand survive.
  @alphabet ~c"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  @code_length 6

  @impl true
  def change(changeset, _opts, _context) do
    set_id = Ash.Changeset.get_argument(changeset, :card_set_id)

    case Catalog.get_card_set(set_id, load: [:cards]) do
      {:ok, set} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:code, code())
        |> Ash.Changeset.force_change_attribute(:seed, :rand.uniform(1 <<< 40))
        |> Ash.Changeset.force_change_attribute(:card_set_name, set.name)
        |> Ash.Changeset.force_change_attribute(:cards, Enum.map(set.cards, &snapshot/1))
        |> Ash.Changeset.after_action(&take_host_seat/2)

      {:error, _} ->
        Ash.Changeset.add_error(changeset, field: :card_set_id, message: "card set not found")
    end
  end

  defp snapshot(card) do
    %{
      "id" => card.code,
      "rows" => card.rows,
      "treasures" => Enum.map(card.treasures, &to_string/1)
    }
  end

  defp take_host_seat(_changeset, match) do
    Pozdedal.Play.Seat
    |> Ash.Changeset.for_create(:host, %{match_id: match.id, player_id: match.host_id})
    |> Ash.create()
    |> case do
      {:ok, _seat} -> {:ok, match}
      error -> error
    end
  end

  @doc "A random invite code."
  def code, do: for(_ <- 1..@code_length, into: "", do: <<Enum.random(@alphabet)>>)
end
