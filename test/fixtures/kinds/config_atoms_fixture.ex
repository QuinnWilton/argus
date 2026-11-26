defmodule Argus.Test.Fixtures.Kinds.ConfigAtoms do
  @moduledoc """
  An atom made where a LiveView's event reaches, from the application's
  configuration. Made of the configuration alone it is the host's own
  choice and no request's. With anything else in it (what a function
  read from the configuration answers when called, the name of an atom
  looked up among the existing ones, a stored row) the path is still
  the request's to take.

  A helper that makes the atom tags it, so it is a function of its own
  that the name is handed to: one that only forwarded to the conversion
  would be read in its caller, as the atom made in place is.
  """

  defmodule Live do
    @moduledoc "The LiveView whose events reach each of the modules below."
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.ConfigAtoms, as: Atoms

    def handle_event("alone", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.ConfigAlone.mode())}

    def handle_event("answered", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.WithAnAnswer.mode())}

    def handle_event("chosen", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.WithAChosenAtom.mode())}

    def handle_event("stored", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.WithAStoredName.mode())}

    def handle_event("stored_through", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.StoredNameThroughHelper.mode())}

    def handle_event("respelled", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.RespelledByHelper.mode())}

    def handle_event("respelled_through", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.RespelledOnTheWay.mode())}

    def handle_event("alone_through", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.ConfigAloneThroughHelper.mode())}

    def handle_event("answered_through", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.AnswerThroughHelper.mode())}

    def handle_event("chosen_through", _params, socket),
      do: {:noreply, Map.put(socket, :mode, Atoms.ChosenAtomThroughHelper.mode())}
  end

  defmodule ConfigAlone do
    @moduledoc "Quiet: the atom is a configured name."
    def mode, do: String.to_atom(Application.get_env(:argus_fixture, :mode, "plain"))
  end

  defmodule WithAnAnswer do
    @moduledoc "Reported: the name is what a configured function answers."
    def mode do
      namer = Application.get_env(:argus_fixture, :namer)
      String.to_atom(Application.get_env(:argus_fixture, :prefix, "") <> namer.())
    end
  end

  defmodule WithAChosenAtom do
    @moduledoc "Reported: the name is built on an atom looked up among the existing ones."
    def mode do
      base = String.to_existing_atom(Application.get_env(:argus_fixture, :mode, "plain"))
      String.to_atom(Atom.to_string(base) <> "_mode")
    end
  end

  defmodule ConfigAloneThroughHelper do
    @moduledoc "Quiet: the configured name, the atom made by a helper."
    def mode, do: named(Application.get_env(:argus_fixture, :mode, "plain"))

    defp named(text), do: {:mode, String.to_atom(text)}
  end

  defmodule AnswerThroughHelper do
    @moduledoc "Reported: what a configured function answers, the atom made by a helper."
    def mode do
      namer = Application.get_env(:argus_fixture, :namer)
      named(Application.get_env(:argus_fixture, :prefix, "") <> namer.())
    end

    defp named(text), do: {:mode, String.to_atom(text)}
  end

  defmodule ChosenAtomThroughHelper do
    @moduledoc "Reported: built on an atom looked up, the new one made by a helper."
    def mode do
      base = String.to_existing_atom(Application.get_env(:argus_fixture, :mode, "plain"))
      named(Atom.to_string(base) <> "_mode")
    end

    defp named(text), do: {:mode, String.to_atom(text)}
  end

  defmodule WithAStoredName do
    @moduledoc "Reported: the name is read from a table any process may have written."
    def mode do
      String.to_atom(
        Application.get_env(:argus_fixture, :prefix, "") <>
          :ets.lookup_element(:fixture_modes, :current, 2)
      )
    end
  end

  defmodule StoredNameThroughHelper do
    @moduledoc "Reported: the same stored name, the atom made by a helper."
    def mode do
      named(
        Application.get_env(:argus_fixture, :prefix, "") <>
          :ets.lookup_element(:fixture_modes, :current, 2)
      )
    end

    defp named(text), do: {:mode, String.to_atom(text)}
  end

  defmodule RespelledByHelper do
    @moduledoc """
    Reported: the helper respells the configured name with a call the
    parameter is not followed through, so the atom is not known to be
    the configuration's alone.
    """
    def mode, do: named(Application.get_env(:argus_fixture, :mode, "Plain"))

    defp named(text), do: String.to_atom(Macro.underscore(text))
  end

  defmodule RespelledOnTheWay do
    @moduledoc "Reported: the same respelling, a helper before the one that makes the atom."
    def mode, do: respelled(Application.get_env(:argus_fixture, :mode, "Plain"))

    defp respelled(text), do: named(Macro.underscore(text))
    defp named(text), do: {:mode, String.to_atom(text)}
  end
end
