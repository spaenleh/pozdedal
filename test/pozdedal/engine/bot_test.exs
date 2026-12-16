defmodule Pozdedal.Engine.BotTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Engine.{Bot, CardSetFile, Game}

  defp cross(id, t), do: Pozdedal.Engine.Card.from_ascii(id, "#.#\n.#{t}.\n#.#")

  test "lays the card that allows a harvest, then claims it" do
    # Start 2x2: k . / . . ; p1 holds an :x card and a :k card.
    cards = [
      cross(:s1, :k),
      cross(:s2, :y),
      cross(:s3, :y),
      cross(:s4, :y),
      cross(:h1, :x),
      cross(:o1, :z),
      cross(:h2, :k),
      cross(:o2, :z)
    ]

    {:ok, game} = Game.new([:p1, :p2], cards, shuffle: false)

    assert {:lay, :h2, pos, rot} = Bot.choose(game, :p1, :rand.seed_s(:exsss, 1))
    {:ok, game} = Game.lay(game, :p1, :h2, pos, rot)
    assert Bot.choose(game, :p1) == {:harvest, [{0, 0}]}
  end

  test "ends the turn when nothing can be harvested and passes when nothing fits" do
    cards = for {t, i} <- Enum.with_index(~w(a b c d e f g h)a), do: cross(:"c#{i}", t)
    {:ok, game} = Game.new([:p1, :p2], cards, shuffle: false)

    {:lay, id, pos, rot} = Bot.choose(game, :p1)
    {:ok, game} = Game.lay(game, :p1, id, pos, rot)
    assert Bot.choose(game, :p1) == :end_turn

    walled = Pozdedal.Engine.Card.from_ascii(:w, "###\n#.#\n###")
    game = %{game | current: 1, phase: :lay, hands: Map.put(game.hands, :p2, [walled])}
    assert Bot.choose(game, :p2) == :pass
  end

  test "bots play a whole game of the original set with legal moves only" do
    {:ok, %{cards: cards}} = CardSetFile.load(CardSetFile.original_path())
    {:ok, game} = Game.new([:a, :b, :c], cards, seed: 5)
    rng = :rand.seed_s(:exsss, 5)

    final =
      Enum.reduce_while(1..500, {game, rng}, fn _, {game, rng} ->
        if game.status == :finished do
          {:halt, {game, rng}}
        else
          player = Game.current_player(game)
          {_, rng} = :rand.uniform_s(rng)
          {:ok, game} = Game.play(game, player, Bot.choose(game, player, rng))
          {:cont, {game, rng}}
        end
      end)
      |> elem(0)

    assert final.status == :finished
    assert final |> Game.scores() |> Map.values() |> Enum.sum() > 0
  end
end
