defmodule Pozdedal.Play.Server do
  @moduledoc """
  One process per started match: holds the engine game, applies moves one at
  a time, appends them to the move log and broadcasts the new game.

  Started on demand and stopped after a while without moves; the database
  holds everything needed to start it again (`Pozdedal.Play.rebuild/1`).

  When a bot is to play, the server plays for it (`Pozdedal.Engine.Bot`)
  after `bot_delay/0` milliseconds, so people can follow its moves.
  """

  use GenServer, restart: :temporary

  require Logger

  alias Pozdedal.Engine.{Bot, Game}
  alias Pozdedal.{Play, Settings}
  alias Pozdedal.Play.Move

  @registry Pozdedal.Play.Registry
  @supervisor Pozdedal.Play.Supervisor
  @idle :timer.minutes(30)

  @doc "The current engine game of a started match."
  @spec game(String.t()) :: {:ok, Game.t()} | {:error, term()}
  def game(match_id), do: call(match_id, :game)

  @doc "Plays `move` for `player` (a player id)."
  @spec play(String.t(), String.t(), Game.move()) :: {:ok, Game.t()} | {:error, term()}
  def play(match_id, player, move), do: call(match_id, {:play, player, move})

  # The registry drops a stopped server a moment after it exits (idle timeout,
  # crash), so a lookup may still return a dead pid: then start a fresh one.
  defp call(match_id, message, retries \\ 3) do
    with {:ok, pid} <- ensure_started(match_id) do
      try do
        GenServer.call(pid, message)
      catch
        :exit, {reason, _} when reason in [:noproc, :normal, :shutdown] and retries > 0 ->
          Process.sleep(10)
          call(match_id, message, retries - 1)
      end
    end
  end

  defp ensure_started(match_id) do
    case Registry.lookup(@registry, match_id) do
      [{pid, _}] ->
        {:ok, pid}

      [] ->
        case DynamicSupervisor.start_child(@supervisor, {__MODULE__, match_id}) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc "Pause before a bot moves (config `:pozdedal, :bot_delay`, default 900 ms)."
  def bot_delay, do: Application.get_env(:pozdedal, :bot_delay, 900)

  def start_link(match_id),
    do: GenServer.start_link(__MODULE__, match_id, name: {:via, Registry, {@registry, match_id}})

  @impl true
  def init(match_id) do
    with {:ok, match} <- Play.get_match(match_id, load: [:moves, seats: :player]),
         {:ok, game} <- Play.rebuild(match) do
      bots = for seat <- match.seats, seat.player.bot, into: MapSet.new(), do: seat.player_id
      level = Settings.parse(match.settings).bot_level

      state = %{
        match: match,
        game: game,
        moves: length(match.moves),
        bots: bots,
        bot_level: level
      }

      {:ok, schedule_bot(state), @idle}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:game, _from, state), do: {:reply, {:ok, state.game}, state, @idle}

  def handle_call({:play, player, move}, _from, state) do
    if MapSet.member?(state.bots, player) do
      {:reply, {:error, :not_your_turn}, state, @idle}
    else
      case apply_move(state, player, move) do
        {:ok, state} -> {:reply, {:ok, state.game}, state, @idle}
        {:error, reason} -> {:reply, {:error, reason}, state, @idle}
      end
    end
  end

  @impl true
  def handle_info(:timeout, state), do: {:stop, :normal, state}

  # `at` is the move count when the bot move was scheduled: a stale message
  # (another move came first) is ignored.
  def handle_info({:bot_move, at}, %{moves: at} = state) do
    game = state.game
    bot = Game.current_player(game)

    state =
      if game.status == :playing and MapSet.member?(state.bots, bot) do
        case apply_move(state, bot, Bot.choose(game, bot, level: state.bot_level)) do
          {:ok, state} ->
            state

          {:error, reason} ->
            Logger.error("match #{state.match.id}: bot move refused: #{inspect(reason)}")
            state
        end
      else
        state
      end

    {:noreply, state, @idle}
  end

  def handle_info({:bot_move, _stale}, state), do: {:noreply, state, @idle}

  defp apply_move(state, player, move) do
    with {:ok, game} <- Game.play(state.game, player, move),
         {:ok, _} <- Play.record_move(state.match.id, player, state.moves, Move.encode(move)) do
      if game.status == :finished, do: Play.finish_match!(state.match)
      Play.broadcast(state.match.id, {:game, game, {player, move}})
      {:ok, schedule_bot(%{state | game: game, moves: state.moves + 1})}
    else
      {:error, %{__exception__: true} = error} ->
        Logger.error("match #{state.match.id}: move not saved: #{Exception.message(error)}")
        {:error, :not_saved}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp schedule_bot(%{game: game} = state) do
    if game.status == :playing and MapSet.member?(state.bots, Game.current_player(game)),
      do: Process.send_after(self(), {:bot_move, state.moves}, bot_delay())

    state
  end
end
