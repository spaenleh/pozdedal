defmodule Pozdedal.Play.Server do
  @moduledoc """
  One process per started match: holds the engine game, applies moves one at
  a time, appends them to the move log and broadcasts the new game.

  Started on demand and stopped after a while without moves; the database
  holds everything needed to start it again (`Pozdedal.Play.rebuild/1`).
  """

  use GenServer, restart: :temporary

  require Logger

  alias Pozdedal.Engine.Game
  alias Pozdedal.Play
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

  defp call(match_id, message) do
    with {:ok, pid} <- ensure_started(match_id), do: GenServer.call(pid, message)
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

  def start_link(match_id),
    do: GenServer.start_link(__MODULE__, match_id, name: {:via, Registry, {@registry, match_id}})

  @impl true
  def init(match_id) do
    with {:ok, match} <- Play.get_match(match_id, load: [:seats, :moves]),
         {:ok, game} <- Play.rebuild(match) do
      {:ok, %{match: match, game: game, moves: length(match.moves)}, @idle}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:game, _from, state), do: {:reply, {:ok, state.game}, state, @idle}

  def handle_call({:play, player, move}, _from, state) do
    with {:ok, game} <- Game.play(state.game, player, move),
         {:ok, _} <- Play.record_move(state.match.id, player, state.moves, Move.encode(move)) do
      if game.status == :finished, do: Play.finish_match!(state.match)
      Play.broadcast(state.match.id, {:game, game, {player, move}})
      {:reply, {:ok, game}, %{state | game: game, moves: state.moves + 1}, @idle}
    else
      {:error, %{__exception__: true} = error} ->
        Logger.error("match #{state.match.id}: move not saved: #{Exception.message(error)}")
        {:reply, {:error, :not_saved}, state, @idle}

      {:error, reason} ->
        {:reply, {:error, reason}, state, @idle}
    end
  end

  @impl true
  def handle_info(:timeout, state), do: {:stop, :normal, state}
end
