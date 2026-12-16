defmodule PozdedalWeb.PageController do
  use PozdedalWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
