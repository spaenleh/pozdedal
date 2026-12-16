defmodule PozdedalWeb.Guest do
  @moduledoc """
  Guest identity. As a plug, gives every browser a random token in its
  session cookie; as an `on_mount` hook, assigns `guest_token` and
  `current_player` (the `Pozdedal.Play.Player` for the token, or `nil` until
  a nickname is chosen). Coming back with the same cookie rejoins one's games.
  """

  import Plug.Conn

  alias Pozdedal.Play

  @session_key "guest_token"

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_session(conn, @session_key) do
      nil -> put_session(conn, @session_key, new_token())
      _token -> conn
    end
  end

  defp new_token, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc "Sets the nickname of the socket's guest, creating the player on first use."
  @spec register(Phoenix.LiveView.Socket.t(), String.t()) ::
          {:ok, Phoenix.LiveView.Socket.t()} | {:error, String.t()}
  def register(socket, nickname) do
    case Play.register_player(socket.assigns.guest_token, nickname) do
      {:ok, player} ->
        {:ok, Phoenix.Component.assign(socket, current_player: player)}

      {:error, _} ->
        {:error, "Pick a nickname of 1 to 24 characters."}
    end
  end

  def on_mount(:default, _params, session, socket) do
    token = session[@session_key]

    {:cont,
     Phoenix.Component.assign(socket,
       guest_token: token,
       current_player: Play.player_for_token(token)
     )}
  end
end
