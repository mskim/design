module Design
  module Views
    # A turbo frame's content when its request can't be served (e.g. a derived size the draft
    # can't resolve, Design::SizedRequest): the frame, by the request's frame id, saying why.
    class FrameError < Design::Views::Base
      register_element :turbo_frame

      def initialize(frame_id:, message:)
        @frame_id = frame_id
        @message = message
      end

      def view_template
        turbo_frame(id: @frame_id) do
          div(class: "p-4") do
            p(class: "rounded-lg border border-red-200 bg-red-50 p-3 text-xs text-red-700", role: "alert",
              data: { frame_error: true }) { @message }
          end
        end
      end
    end
  end
end
