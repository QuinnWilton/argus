defmodule Argus.Test.Fixtures.Kinds.DigestEncodingOptions do
  @moduledoc """
  A MAC encoded with `:base64.encode/2` or `:base64.decode/2`, the
  arities that take options, is still the MAC: a constant-time compare
  of it gates the decode behind it, as one encoded with the shorter
  arities does.
  """

  defmodule Gated do
    @moduledoc "Reported a step down: the decode is behind a compare of the encoded MAC."
    @compile {:no_warn_undefined, Plug.Crypto}

    def encoded(data, digest, secret) do
      expected = :base64.encode(:crypto.mac(:hmac, :sha256, secret, data), %{mode: :urlsafe})

      if Plug.Crypto.secure_compare(digest, expected) do
        {:ok, :erlang.binary_to_term(data)}
      else
        {:error, :bad_signature}
      end
    end

    # A round trip leaves the MAC what it was.
    def decoded(data, digest, secret) do
      mac = :crypto.mac(:hmac, :sha256, secret, data)
      expected = :base64.decode(:base64.encode(mac), %{padding: false})

      if Plug.Crypto.secure_compare(digest, expected) do
        {:ok, :erlang.binary_to_term(data)}
      else
        {:error, :bad_signature}
      end
    end
  end

  defmodule Checksum do
    @moduledoc "Reported in full: what is encoded and compared is a hash the sender can compute."
    @compile {:no_warn_undefined, Plug.Crypto}

    def encoded(data, sum) do
      expected = :base64.encode(:crypto.hash(:sha256, data), %{mode: :urlsafe})

      if Plug.Crypto.secure_compare(sum, expected) do
        {:ok, :erlang.binary_to_term(data)}
      else
        {:error, :bad_checksum}
      end
    end
  end
end
