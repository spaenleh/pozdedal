defmodule Pozdedal.Engine.GeneratorTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Pozdedal.Engine.{Bot, Card, Game, Generator}

  defp doors(card) do
    last = card.size - 1

    for {x, y} <- card.paths, x in [0, last] or y in [0, last] do
      cond do
        y == 0 -> :top
        y == last -> :bottom
        x == 0 -> :left
        true -> :right
      end
    end
  end

  test "the same seed and options give the same cards" do
    assert Generator.generate(7) == Generator.generate(7)
    refute Generator.generate(7) == Generator.generate(8)
    assert length(Generator.generate(1, count: 30)) == 30
  end

  property "every card is well formed" do
    check all seed <- integer(1..100_000),
              per_card <- integer(1..3),
              kinds <- integer(8..25),
              max_runs: 50 do
      cards = Generator.generate(seed, count: 30, treasures: per_card, kinds: kinds)

      for card <- cards do
        assert card.size == 5
        sides = doors(card)
        assert length(sides) in 2..4
        assert length(Enum.uniq(sides)) == length(sides), "one door per side"
        refute Enum.any?(card.paths, fn {x, y} -> x in [0, 4] and y in [0, 4] end)

        assert map_size(card.treasures) == per_card
        assert card.treasures |> Map.values() |> Enum.uniq() |> length() == per_card
        assert Enum.all?(Map.keys(card.treasures), &MapSet.member?(card.paths, &1))

        {rows, ts} = Card.to_rows(card)
        assert {:ok, ^card} = Card.from_rows(card.id, rows, ts)
      end

      counts = cards |> Enum.flat_map(&Map.values(&1.treasures)) |> Enum.frequencies()
      assert map_size(counts) == min(kinds, 30 * per_card)
      {lo, hi} = counts |> Map.values() |> Enum.min_max()
      assert hi - lo <= 1
    end
  end

  test "bots can play a generated set to the end" do
    cards = Generator.generate(3, count: 30, treasures: 2, kinds: 8)
    {:ok, game} = Game.new([:a, :b], cards, seed: 3)

    final =
      Enum.reduce_while(1..400, game, fn _, game ->
        if game.status == :finished do
          {:halt, game}
        else
          p = Game.current_player(game)
          {:ok, game} = Game.play(game, p, Bot.choose(game, p, rng: :rand.seed_s(:exsss, 1)))
          {:cont, game}
        end
      end)

    assert final.status == :finished
  end
end
