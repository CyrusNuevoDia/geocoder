defmodule Geocoder.Bounds do
  @moduledoc """
  The bounding box of a result, found in the `:bounds` field of `Geocoder.Coords`.

  `:top` and `:bottom` are latitudes, `:left` and `:right` are longitudes.
  """

  @type t :: %__MODULE__{
          top: float() | nil,
          right: float() | nil,
          bottom: float() | nil,
          left: float() | nil
        }

  defstruct top: nil, right: nil, bottom: nil, left: nil
end
