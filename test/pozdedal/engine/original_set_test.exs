defmodule Pozdedal.Engine.OriginalSetTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Engine.{Board, Card, CardSetFile, Game, Treasures}

  setup_all do
    {:ok, set} = CardSetFile.load(CardSetFile.original_path())
    %{set: set}
  end

  test "has 50 cards of size 5", %{set: set} do
    assert length(set.cards) == 50
    assert Enum.all?(set.cards, &(&1.size == 5))
  end

  test "every treasure kind appears exactly 4 times", %{set: set} do
    counts = set.cards |> Enum.flat_map(&Map.values(&1.treasures)) |> Enum.frequencies()
    assert Map.keys(counts) |> Enum.sort() == Enum.sort(Treasures.kinds())
    assert Enum.all?(Map.values(counts), &(&1 == 4))
  end

  test "every card has 2 treasures on path cells and at least one edge opening", %{set: set} do
    for card <- set.cards do
      assert map_size(card.treasures) == 2, "card #{card.id}"

      assert Enum.all?(Map.keys(card.treasures), &MapSet.member?(card.paths, &1)),
             "card #{card.id}"

      assert Enum.any?(card.paths, fn {x, y} -> x in [0, 4] or y in [0, 4] end), "card #{card.id}"
    end
  end

  test "encoding the loaded set gives back the file byte for byte", %{set: set} do
    assert CardSetFile.encode(set.name, set.cards) == File.read!(CardSetFile.original_path())
  end

  test "from_rows rejects broken cards" do
    assert {:error, _} = Card.from_rows(:x, ["###", "#1#"], ["map"])
    assert {:error, _} = Card.from_rows(:x, ["###", "#1#", "###"], ["sword"])
    assert {:error, _} = Card.from_rows(:x, ["###", "#.#", "###"], ["map"])
    assert {:error, _} = Card.from_rows(:x, ["#1#", "#1#", "###"], ["map"])
    assert {:ok, _} = Card.from_rows(:x, ["#1#", "#2#", "###"], ["map", "key"])
  end

  test "a full game with the real cards plays to the end", %{set: set} do
    for seed <- 1..20 do
      {:ok, game} = Game.new([:a, :b, :c], set.cards, seed: seed)
      final = play_greedy(game)
      assert final.status == :finished
      assert Board.connected?(final.board)
    end
  end

  # Lays the first legal card and claims the first valid single harvest.
  defp play_greedy(%{status: :finished} = game), do: game

  defp play_greedy(game) do
    player = Game.current_player(game)

    moves =
      for card <- game.hands[player],
          {pos, rot} <- Board.legal_placements(game.board, card),
          do: {card.id, pos, rot}

    game =
      case moves do
        [] ->
          {:ok, game} = Game.pass(game, player)
          game

        [{id, pos, rot} | _] ->
          {:ok, game} = Game.lay(game, player, id, pos, rot)

          Board.positions(game.board)
          |> Enum.find_value(fn target ->
            case Game.harvest(game, player, [target]) do
              {:ok, g} -> g
              {:error, _} -> nil
            end
          end)
          |> Kernel.||(elem(Game.end_turn(game, player), 1))
      end

    play_greedy(game)
  end
end
