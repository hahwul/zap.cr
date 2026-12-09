require "../src/zap"

client = Zap::Client.new(
  base_url: ENV.fetch("ZAP_URL", "http://localhost:8080"),
  api_key: ENV.fetch("ZAP_API_KEY", ""),
)

# The report uses alerts already recorded in the current ZAP session.

result = client.reports.generate(
  title: "zap.cr example report",
  template: "traditional-html",
  report_file_name: "zap-report",
  # A directory on the machine ZAP runs on (inside the container for Docker).
  report_dir: Dir.current,
)

puts "Report generated:"
puts result.to_pretty_json

client.close
