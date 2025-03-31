# INFO: monkey patch for deep-seek
class Langchain::Assistant::Messages::OpenAIMessage
  def build_content_array
    content
  end
end
