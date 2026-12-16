defmodule Pozdedal.Engine.GamePropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Pozdedal.Engine.{Board, Card, Game}

  @kinds [:a, :b, :c, :d]

  # A random 3x3 card: random corridors, two treasures on forced path cells.
  defp card_gen do
    gen all mask <- list_of(boolean(), length: 9),
            t1 <- member_of(@kinds),
            t2 <- member_of(@kinds) do
      paths =
        for {true, i} <- Enum.with_index(mask),
            into: MapSet.new([{0, 0}, {1, 1}]),
            do: {rem(i, 3), div(i, 3)}

      %Card{id: make_ref(), size: 3, paths: paths, treasures: %{{0, 0} => t1, {1, 1} => t2}}
    end
  end

  property "random play keeps one clump, conserves cards and always ends" do
    check all cards <- list_of(card_gen(), min_length: 12, max_length: 30),
              players <- member_of([[:p1, :p2], [:p1, :p2, :p3], [:p1, :p2, :p3, :p4]]),
              seed <- integer(1..1_000_000),
              max_runs: 200 do
      if length(cards) >= 4 + 2 * length(players) do
        {:ok, game} = Game.new(players, cards, seed: seed)
        rng = :rand.seed_s(:exsss, seed)
        final = play(game, rng, length(cards), 0)

        assert final.status == :finished
      end
    end
  end

  defp play(%{status: :finished} = game, _rng, _total, _steps), do: game

  defp play(game, rng, total, steps) do
    # every action is one lay, harvest attempt or pass: bounded by a generous limit
    assert steps < total * 4, "game did not end"

    player = Game.current_player(game)

    {game, rng} =
      if Game.can_lay?(game, player) do
        {game, rng} = random_lay(game, player, rng)
        random_harvest_or_end(game, player, rng)
      else
        {:ok, game} = Game.pass(game, player)
        {game, rng}
      end

    check_invariants(game, total)
    play(game, rng, total, steps + 1)
  end

  defp random_lay(game, player, rng) do
    options =
      for card <- game.hands[player],
          {pos, rot} <- Board.legal_placements(game.board, card),
          do: {card.id, pos, rot}

    {{id, pos, rot}, rng} = pick(options, rng)
    {:ok, game} = Game.lay(game, player, id, pos, rot)
    {game, rng}
  end

  defp random_harvest_or_end(game, player, rng) do
    # a few random claims: invalid ones must leave the game unchanged
    {game, rng} =
      Enum.reduce(1..3, {game, rng}, fn
        _, {%{phase: :lay} = g, r} ->
          {g, r}

        _, {g, r} ->
          {targets, r} = random_targets(g, r)

          case Game.harvest(g, player, targets) do
            {:ok, g2} ->
              {g2, r}

            {:error, _} ->
              {g, r}
          end
      end)

    if game.phase == :harvest and Game.current_player(game) == player do
      {:ok, game} = Game.end_turn(game, player)
      {game, rng}
    else
      {game, rng}
    end
  end

  defp random_targets(game, rng) do
    positions = Board.positions(game.board) -- [game.laid_pos]
    {n, rng} = :rand.uniform_s(2, rng)

    Enum.map_reduce(1..n, rng, fn _, r -> pick(positions, r) end)
  end

  defp pick(list, rng) do
    {i, rng} = :rand.uniform_s(length(list), rng)
    {Enum.at(list, i - 1), rng}
  end

  defp check_invariants(game, total) do
    assert Board.connected?(game.board)

    in_play =
      length(Board.positions(game.board)) + length(game.deck) +
        (game.hands |> Map.values() |> Enum.map(&length/1) |> Enum.sum()) +
        (game.harvested |> Map.values() |> Enum.map(&length/1) |> Enum.sum())

    assert in_play == total
    assert Enum.all?(Map.values(game.hands), &(length(&1) <= game.hand_size))
  end
end
