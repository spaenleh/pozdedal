defmodule Pozdedal.PlayTest do
  # The match server runs in its own process and shares the sandbox connection.
  use Pozdedal.DataCase, async: false

  alias Pozdedal.Engine.{Board, Game}
  alias Pozdedal.Play
  alias Pozdedal.Play.{Move, Server}

  setup do
    on_exit(fn ->
      for {_, pid, _, _} <- DynamicSupervisor.which_children(Pozdedal.Play.Supervisor),
          do: DynamicSupervisor.terminate_child(Pozdedal.Play.Supervisor, pid)
    end)

    ann = Play.register_player!("token-ann", "Ann")
    bob = Play.register_player!("token-bob", "Bob")
    %{ann: ann, bob: bob}
  end

  defp started_match(ann, bob) do
    {:ok, match} = Play.open(ann)
    {:ok, _} = Play.join(match, bob)
    {:ok, match} = Play.start(match, ann)
    match
  end

  # A legal lay for the current player.
  defp a_lay(game) do
    player = Game.current_player(game)

    Enum.find_value(game.hands[player], fn card ->
      case Board.legal_placements(game.board, card) do
        [{pos, rot} | _] -> {player, {:lay, card.id, pos, rot}}
        [] -> nil
      end
    end)
  end

  describe "players" do
    test "registering again with the same token renames the guest", %{ann: ann} do
      assert Play.register_player!("token-ann", "Annie").id == ann.id
      assert Play.player_for_token("token-ann").nickname == "Annie"
      assert Play.player_for_token("unknown") == nil
      refute ann.token_hash =~ "token-ann"
    end
  end

  describe "lobby" do
    test "open seats the host and copies the card set", %{ann: ann} do
      {:ok, match} = Play.open(ann)
      match = Ash.load!(match, :seats)

      assert match.status == :lobby
      assert String.length(match.code) == 6
      assert length(match.cards) == 50
      assert [%{player_id: id, position: 0}] = match.seats
      assert id == ann.id
    end

    test "players join in order, up to four, and not twice", %{ann: ann, bob: bob} do
      {:ok, match} = Play.open(ann)
      assert {:ok, %{position: 1}} = Play.join(match, bob)
      assert {:error, _} = Play.join(match, bob)

      for n <- 3..4, do: {:ok, _} = Play.join(match, Play.register_player!("t#{n}", "P#{n}"))
      assert {:error, error} = Play.join(match, Play.register_player!("t5", "P5"))
      assert Exception.message(error) =~ "full"
    end

    test "only the host starts, with at least two players", %{ann: ann, bob: bob} do
      {:ok, match} = Play.open(ann)
      assert {:error, error} = Play.start(match, ann)
      assert Exception.message(error) =~ "at least two"

      {:ok, _} = Play.join(match, bob)
      assert {:error, :not_host} = Play.start(match, bob)
      assert {:ok, %{status: :playing}} = Play.start(match, ann)
      assert {:error, _} = Play.join(match, Play.register_player!("t3", "Cy"))
    end

    test "a guest may leave the lobby but the host may not", %{ann: ann, bob: bob} do
      {:ok, match} = Play.open(ann)
      {:ok, _} = Play.join(match, bob)

      Play.subscribe(match.id)
      assert :ok = Play.leave(match, bob)
      assert_receive :lobby
      assert {:error, _} = Play.leave(match, ann)
    end

    test "lists a player's unfinished matches", %{ann: ann, bob: bob} do
      {:ok, match} = Play.open(ann)
      assert [%{id: id}] = Play.active_matches!(ann.id)
      assert id == match.id
      assert Play.active_matches!(bob.id) == []
    end
  end

  describe "moves" do
    test "encode and decode round-trip through JSON" do
      for move <- [{:lay, "o01", {-1, 2}, 3}, {:harvest, [{0, 0}, {2, -1}]}, :end_turn, :pass] do
        assert move |> Move.encode() |> Jason.encode!() |> Jason.decode!() |> Move.decode() ==
                 move
      end
    end
  end

  describe "server" do
    test "plays, logs and broadcasts moves; a restarted server replays the log",
         %{ann: ann, bob: bob} do
      match = started_match(ann, bob)
      Play.subscribe(match.id)

      {:ok, game} = Server.game(match.id)
      assert Game.current_player(game) == ann.id

      assert {:error, :not_your_turn} = Server.play(match.id, bob.id, :end_turn)

      {player, lay} = a_lay(game)
      assert {:ok, game} = Server.play(match.id, player, lay)
      assert_receive {:game, ^game, {^player, ^lay}}
      assert {:ok, game} = Server.play(match.id, player, :end_turn)

      [{pid, _}] = Registry.lookup(Pozdedal.Play.Registry, match.id)
      ref = Process.monitor(pid)
      DynamicSupervisor.terminate_child(Pozdedal.Play.Supervisor, pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}

      assert {:ok, ^game} = Server.game(match.id)
      assert Game.current_player(game) == bob.id
    end

    test "a lobby has no game yet", %{ann: ann} do
      {:ok, match} = Play.open(ann)
      assert {:error, :not_started} = Server.game(match.id)
    end
  end
end
