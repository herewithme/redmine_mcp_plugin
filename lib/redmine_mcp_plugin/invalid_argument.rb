# frozen_string_literal: true

module RedmineMcpPlugin
  # An argument of the wrong shape, the schema's kind of error. A tool that
  # collects per-field refusals lets these through at once.
  #
  # In its own file so Zeitwerk can load it by name: defined beside ToolError,
  # it was found only once something had loaded ToolError, and the first raise
  # of a request that had not was a NameError, answered as an internal error.
  class InvalidArgument < ToolError; end
end
