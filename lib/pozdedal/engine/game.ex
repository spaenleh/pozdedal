defmodule Pozdedal.Engine.Game do
  @moduledoc """
  The rules of a game as pure functions: every action takes a game and returns
  `{:ok, game}` or `{:error, reason}`, leaving the game untouched on error.

  A turn is: `lay/5` one card from the hand, then either `harvest/3` (which ends
  the turn when the claim is valid) or `end_turn/2`. A player who cannot lay
  any card calls `pass/2` and keeps their hand.
  """

  alias Pozdedal.Engine.{Board, Card}

  @start_positions [{0, 0}, {1, 0}, {0, 1}, {1, 1}]

  @enforce_keys [:players, :hands, :deck, :board, :harvested]
  defstruct [
    :players,
    :hands,
    :deck,
    :board,
    :harvested,
    :laid_pos,
    hand_size: 2,
    current: 0,
    phase: :lay,
    status: :playing,
    passed: MapSet.new()
  ]

  @type player :: term()
  @type t :: %__MODULE__{
          players: [player()],
          hands: %{player() => [Card.t()]},
          deck: [Card.t()],
          board: Board.t(),
          harvested: %{player() => [Card.t()]},
          laid_pos: Board.pos() | nil,
          hand_size: pos_integer(),
          current: non_neg_integer(),
          phase: :lay | :harvest,
          status: :playing | :finished,
          passed: MapSet.t(player())
        }

  @doc """
  Starts a game. Options:

    * `:shuffle` — shuffle the cards first (default `true`)
    * `:seed` — integer seed for a reproducible shuffle
    * `:hand_size` — cards per hand (default 2)
  """
  @spec new([player()], [Card.t()], keyword()) ::
          {:ok, t()} | {:error, :player_count | :not_enough_cards}
  def new(players, cards, opts \\ []) do
    hand_size = Keyword.get(opts, :hand_size, 2)
    needed = length(@start_positions) + hand_size * length(players)

    cond do
      length(players) not in 2..4 ->
        {:error, :player_count}

      length(cards) < needed ->
        {:error, :not_enough_cards}

      true ->
        cards = if Keyword.get(opts, :shuffle, true), do: shuffle(cards, opts[:seed]), else: cards
        {start, rest} = Enum.split(cards, length(@start_positions))
        {dealt, deck} = Enum.split(rest, hand_size * length(players))

        board =
          @start_positions
          |> Enum.zip(start)
          |> Enum.reduce(Board.new(), fn {pos, card}, b -> Board.put(b, pos, card, 0) end)

        hands =
          dealt
          |> Enum.with_index()
          |> Enum.group_by(
            fn {_c, i} -> Enum.at(players, rem(i, length(players))) end,
            &elem(&1, 0)
          )

        {:ok,
         %__MODULE__{
           players: players,
           hands: hands,
           deck: deck,
           board: board,
           harvested: Map.new(players, &{&1, []}),
           hand_size: hand_size
         }}
    end
  end

  @typedoc "A move as stored in a game's move log."
  @type move ::
          {:lay, term(), Board.pos(), integer()}
          | {:harvest, [Board.pos()]}
          | :end_turn
          | :pass

  @doc "Applies one move for `player` (see `t:move/0`)."
  @spec play(t(), player(), move()) :: {:ok, t()} | {:error, term()}
  def play(game, player, {:lay, card_id, pos, rotation}),
    do: lay(game, player, card_id, pos, rotation)

  def play(game, player, {:harvest, targets}), do: harvest(game, player, targets)
  def play(game, player, :end_turn), do: end_turn(game, player)
  def play(game, player, :pass), do: pass(game, player)
  def play(_game, _player, _move), do: {:error, :unknown_move}

  @spec current_player(t()) :: player()
  def current_player(game), do: Enum.at(game.players, game.current)

  @spec lay(t(), player(), term(), Board.pos(), integer()) :: {:ok, t()} | {:error, term()}
  def lay(game, player, card_id, pos, rotation) do
    with :ok <- check_turn(game, player, :lay),
         {:ok, card} <- find_in_hand(game, player, card_id),
         {:ok, board} <- Board.place(game.board, pos, card, rotation) do
      hand = Enum.reject(game.hands[player], &(&1.id == card_id))

      {:ok,
       %{
         game
         | board: board,
           hands: Map.put(game.hands, player, hand),
           phase: :harvest,
           laid_pos: pos,
           passed: MapSet.new()
       }}
    end
  end

  @doc "Claims the cards at `targets`; a valid claim takes them and ends the turn."
  @spec harvest(t(), player(), [Board.pos()]) :: {:ok, t()} | {:error, term()}
  def harvest(game, player, targets) do
    with :ok <- check_turn(game, player, :harvest),
         {:ok, _kind} <- Board.validate_harvest(game.board, game.laid_pos, targets) do
      targets = Enum.uniq(targets)
      taken = Enum.map(targets, &Board.at(game.board, &1))

      game = %{
        game
        | board: Board.remove(game.board, targets),
          harvested: Map.update!(game.harvested, player, &(&1 ++ taken))
      }

      {:ok, finish_turn(game, player)}
    end
  end

  @spec end_turn(t(), player()) :: {:ok, t()} | {:error, term()}
  def end_turn(game, player) do
    with :ok <- check_turn(game, player, :harvest) do
      {:ok, finish_turn(game, player)}
    end
  end

  @spec pass(t(), player()) :: {:ok, t()} | {:error, term()}
  def pass(game, player) do
    with :ok <- check_turn(game, player, :lay) do
      if can_lay?(game, player) do
        {:error, :has_legal_move}
      else
        game = %{game | passed: MapSet.put(game.passed, player)}
        {:ok, advance(game)}
      end
    end
  end

  @spec can_lay?(t(), player()) :: boolean()
  def can_lay?(game, player) do
    Enum.any?(game.hands[player], &(Board.legal_placements(game.board, &1) != []))
  end

  @spec scores(t()) :: %{player() => non_neg_integer()}
  def scores(game), do: Map.new(game.harvested, fn {p, cards} -> {p, length(cards)} end)

  @doc "The players with the most harvested cards (several on a tie)."
  @spec winners(t()) :: [player()]
  def winners(game) do
    scores = scores(game)
    best = scores |> Map.values() |> Enum.max()
    Enum.filter(game.players, &(scores[&1] == best))
  end

  # -- turn flow ----------------------------------------------------------------

  defp check_turn(%{status: :finished}, _player, _phase), do: {:error, :game_over}

  defp check_turn(game, player, phase) do
    cond do
      current_player(game) != player -> {:error, :not_your_turn}
      game.phase != phase -> {:error, :wrong_phase}
      true -> :ok
    end
  end

  defp find_in_hand(game, player, card_id) do
    case Enum.find(game.hands[player], &(&1.id == card_id)) do
      nil -> {:error, :card_not_in_hand}
      card -> {:ok, card}
    end
  end

  defp finish_turn(game, player) do
    hand = game.hands[player]
    {drawn, deck} = Enum.split(game.deck, max(game.hand_size - length(hand), 0))

    advance(%{game | hands: Map.put(game.hands, player, hand ++ drawn), deck: deck})
  end

  # Moves play to the next player holding cards, or ends the game when nobody
  # holds cards or everyone holding cards has passed since the last card was laid.
  defp advance(game) do
    game = %{game | phase: :lay, laid_pos: nil}
    holders = Enum.filter(game.players, &(game.hands[&1] != []))

    if holders == [] or Enum.all?(holders, &MapSet.member?(game.passed, &1)) do
      %{game | status: :finished}
    else
      count = length(game.players)

      next =
        1..count
        |> Enum.map(&rem(game.current + &1, count))
        |> Enum.find(&(Enum.at(game.players, &1) in holders))

      %{game | current: next}
    end
  end

  defp shuffle(cards, seed) do
    state = :rand.seed_s(:exsss, seed || :erlang.unique_integer([:positive]))

    {keyed, _} =
      Enum.map_reduce(cards, state, fn card, s ->
        {r, s} = :rand.uniform_s(s)
        {{r, card}, s}
      end)

    keyed |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))
  end
end
