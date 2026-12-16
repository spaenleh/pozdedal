defmodule Pozdedal.Play.Changes.StartMatch do
  @moduledoc """
  Moves a lobby with 2 to 4 seated players into play. With a generated deck
  (see `Pozdedal.Settings`) the cards are generated from the match seed now
  and stored, so the game never depends on a later version of the generator.
  """

  alias Pozdedal.Settings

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
        changeset
        |> Ash.Changeset.force_change_attribute(:status, :playing)
        |> generate_cards(match)
    end
  end

  defp generate_cards(changeset, match) do
    case Settings.parse(match.settings) do
      %Settings{deck: :generated} = settings ->
        cards = settings |> Settings.cards(match.seed, []) |> Enum.map(&Pozdedal.Play.snapshot/1)

        changeset
        |> Ash.Changeset.force_change_attribute(:cards, cards)
        |> Ash.Changeset.force_change_attribute(:card_set_name, "Random")

      _ ->
        changeset
    end
  end
end
