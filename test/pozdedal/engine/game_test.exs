defmodule Pozdedal.Engine.GameTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Engine.{Board, Card, Game}

  defp cross(id, t \\ nil) do
    mid = if t, do: Atom.to_string(t), else: "."
    Card.from_ascii(id, "#.#\n.#{mid}.\n#.#")
  end

  defp walled(id), do: Card.from_ascii(id, "###\n#.#\n###")

  defp crosses(n), do: for(i <- 1..n, do: cross(:"c#{i}"))

  # With shuffle: false the first 4 cards form the 2x2 start, in the order
  # {0,0} {1,0} {0,1} {1,1}; then hands are dealt round-robin; the rest is the deck.
  defp new_game(cards, players \\ [:p1, :p2]) do
    {:ok, game} = Game.new(players, cards, shuffle: false)
    game
  end

  defp hand_ids(game, player), do: Enum.map(game.hands[player], & &1.id)

  describe "new/3" do
    test "sets up a 2x2 start, deals 2 cards each and keeps the rest as the deck" do
      game = new_game(crosses(12))

      assert Board.at(game.board, {0, 0}).id == :c1
      assert Board.at(game.board, {1, 1}).id == :c4
      assert hand_ids(game, :p1) == [:c5, :c7]
      assert hand_ids(game, :p2) == [:c6, :c8]
      assert length(game.deck) == 4
      assert Game.current_player(game) == :p1
      assert game.phase == :lay
      assert game.status == :playing
    end

    test "accepts 2 to 4 players" do
      assert {:error, :player_count} = Game.new([:solo], crosses(12))
      assert {:error, :player_count} = Game.new([:a, :b, :c, :d, :e], crosses(30))
      assert {:ok, _} = Game.new([:a, :b, :c, :d], crosses(12))
    end

    test "needs enough cards for the start and the hands" do
      assert {:error, :not_enough_cards} = Game.new([:a, :b], crosses(7))
      assert {:error, :not_enough_cards} = Game.new([:a, :b], crosses(9), hand_size: 3)
    end

    test "takes a hand size and a mode" do
      {:ok, g} = Game.new([:a, :b], crosses(20), hand_size: 4, mode: :hard)
      assert length(g.hands[:a]) == 4
      assert g.mode == :hard
      assert {:error, :bad_option} = Game.new([:a, :b], crosses(20), hand_size: 0)
      assert {:error, :bad_option} = Game.new([:a, :b], crosses(20), mode: :silly)
    end

    test "shuffling is deterministic for a given seed" do
      {:ok, g1} = Game.new([:a, :b], crosses(20), seed: 42)
      {:ok, g2} = Game.new([:a, :b], crosses(20), seed: 42)
      {:ok, g3} = Game.new([:a, :b], crosses(20), seed: 7)

      assert g1.deck == g2.deck
      refute g1.deck == g3.deck
    end
  end

  describe "lay/5" do
    setup do: %{game: new_game(crosses(12))}

    test "lays a card from the current player's hand and opens the harvest phase", %{game: g} do
      assert {:ok, g} = Game.lay(g, :p1, :c5, {2, 0}, 0)
      assert Board.at(g.board, {2, 0}).id == :c5
      assert hand_ids(g, :p1) == [:c7]
      assert g.phase == :harvest
      assert g.laid_pos == {2, 0}
    end

    test "rejects out-of-turn, unknown cards and illegal positions", %{game: g} do
      assert {:error, :not_your_turn} = Game.lay(g, :p2, :c6, {2, 0}, 0)
      assert {:error, :card_not_in_hand} = Game.lay(g, :p1, :c6, {2, 0}, 0)
      assert {:error, :not_adjacent} = Game.lay(g, :p1, :c5, {5, 5}, 0)
    end

    test "only one card per turn", %{game: g} do
      {:ok, g} = Game.lay(g, :p1, :c5, {2, 0}, 0)
      assert {:error, :wrong_phase} = Game.lay(g, :p1, :c7, {3, 0}, 0)
    end
  end

  describe "end_turn/2" do
    test "draws back up to 2 and passes play to the next player" do
      g = new_game(crosses(12))
      {:ok, g} = Game.lay(g, :p1, :c5, {2, 0}, 0)
      assert {:ok, g} = Game.end_turn(g, :p1)

      assert hand_ids(g, :p1) == [:c7, :c9]
      assert length(g.deck) == 3
      assert Game.current_player(g) == :p2
      assert g.phase == :lay
    end

    test "is only possible after laying" do
      g = new_game(crosses(12))
      assert {:error, :wrong_phase} = Game.end_turn(g, :p1)
    end
  end

  describe "harvest/3" do
    setup do
      # start: k k / . k   p1 holds a :k cross, lays it right of d
      cards =
        [cross(:a, :k), cross(:b, :k), cross(:c), cross(:d, :k), cross(:h1, :k)] ++ crosses(7)

      {:ok, g} = Game.lay(new_game(cards), :p1, :h1, {2, 1}, 0)
      %{game: g}
    end

    test "takes the claimed cards and ends the turn", %{game: g} do
      assert {:ok, g} = Game.harvest(g, :p1, [{1, 0}])
      assert Enum.map(g.harvested[:p1], & &1.id) == [:b]
      assert Board.at(g.board, {1, 0}) == nil
      assert Game.current_player(g) == :p2
      assert length(g.hands[:p1]) == 2
    end

    test "a wrong claim changes nothing and may be retried", %{game: g} do
      assert {:error, :no_common_treasure} = Game.harvest(g, :p1, [{0, 1}])
      assert {:error, :breaks_clump} = Game.harvest(g, :p1, [{1, 0}, {1, 1}])
      assert {:ok, _} = Game.harvest(g, :p1, [{0, 0}, {1, 0}])
    end

    test "records the outcome in last_claim", %{game: g} do
      {:ok, g} = Game.harvest(g, :p1, [{1, 0}])
      assert g.last_claim == {:p1, :harvested}
    end

    test "in hard mode a wrong claim ends the turn without a harvest", %{game: g} do
      g = %{g | mode: :hard}
      assert {:ok, g} = Game.harvest(g, :p1, [{0, 1}])
      assert g.harvested[:p1] == []
      assert Board.at(g.board, {0, 1}) != nil
      assert g.last_claim == {:p1, {:refused, :no_common_treasure}}
      assert Game.current_player(g) == :p2
    end

    test "take_back/2 returns the laid card and lets the player lay again", %{game: g} do
      assert {:ok, back} = Game.take_back(g, :p1)
      assert back.phase == :lay
      assert Board.at(back.board, {2, 1}) == nil
      assert :h1 in hand_ids(back, :p1)
      assert {:ok, _} = Game.lay(back, :p1, :h1, {-1, 0}, 0)
      assert {:error, :not_your_turn} = Game.take_back(g, :p2)
      assert {:error, :wrong_phase} = Game.take_back(back, :p1)
      assert {:error, :no_take_back} = Game.take_back(%{g | mode: :hard}, :p1)
    end

    test "in hard mode an empty claim is still just refused", %{game: g} do
      assert {:error, :no_targets} = Game.harvest(%{g | mode: :hard}, :p1, [])
    end

    test "is only possible after laying, by the current player", %{game: g} do
      assert {:error, :not_your_turn} = Game.harvest(g, :p2, [{1, 0}])
      fresh = new_game(crosses(12))
      assert {:error, :wrong_phase} = Game.harvest(fresh, :p1, [{1, 0}])
    end
  end

  describe "pass/2" do
    test "is refused while a card can be laid" do
      assert {:error, :has_legal_move} = Game.pass(new_game(crosses(12)), :p1)
    end

    test "keeps the hand and moves on; a full round of passes ends the game" do
      g = new_game(for i <- 1..10, do: walled(:"w#{i}"))
      assert {:ok, g} = Game.pass(g, :p1)
      assert length(g.hands[:p1]) == 2
      assert Game.current_player(g) == :p2
      assert g.status == :playing

      assert {:ok, g} = Game.pass(g, :p2)
      assert g.status == :finished
    end
  end

  describe "end of game" do
    test "the game ends when the deck and every hand are empty" do
      g = new_game(crosses(8))
      g = Enum.reduce(1..4, g, fn _, g -> play_any(g) end)
      assert g.status == :finished
      assert {:error, :game_over} = Game.pass(g, :p1)
    end

    test "players with an empty hand are skipped" do
      # p1 gets c5 c7, p2 gets c6 c8, deck has c9
      g = new_game(crosses(9))
      # p1 lays and draws c9; p2 lays; p1 lays; p2 lays (empty now); p1 lays (empty)
      g = Enum.reduce(1..4, g, fn _, g -> play_any(g) end)
      assert Game.current_player(g) == :p1
      assert length(g.hands[:p2]) == 0
      g = play_any(g)
      assert g.status == :finished
    end

    test "scores and winners count harvested cards, ties shared" do
      g = %{new_game(crosses(12)) | harvested: %{p1: [cross(:x), cross(:y)], p2: [cross(:z)]}}
      assert Game.scores(g) == %{p1: 2, p2: 1}
      assert Game.winners(g) == [:p1]

      g = %{g | harvested: %{p1: [cross(:x)], p2: [cross(:z)]}}
      assert Game.winners(g) == [:p1, :p2]
    end
  end

  defp play_any(g) do
    player = Game.current_player(g)
    [card | _] = g.hands[player]
    [{pos, rot} | _] = Board.legal_placements(g.board, card)
    {:ok, g} = Game.lay(g, player, card.id, pos, rot)
    {:ok, g} = Game.end_turn(g, player)
    g
  end

  describe "play/3" do
    test "dispatches moves and rejects unknown ones" do
      game = new_game(crosses(12))
      [card | _] = game.hands[:p1]
      [{pos, rot} | _] = Board.legal_placements(game.board, card)

      assert {:ok, laid} = Game.play(game, :p1, {:lay, card.id, pos, rot})
      assert {:ok, ended} = Game.play(laid, :p1, :end_turn)
      assert Game.current_player(ended) == :p2
      assert {:error, :unknown_move} = Game.play(game, :p1, :dance)
    end
  end
end
