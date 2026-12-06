#!/usr/bin/env ruby
# Checks every internal reference in the built site: links, images, video sources and posters,
# srcset candidates, the lightbox's data-full / data-video / data-src paths, inline url() fills,
# and #fragments against the ids on the target page. External URLs are skipped; they fail for
# reasons that have nothing to do with this site and would make deploys flaky.
#
#   jekyll build && ruby scripts/check_links.rb            # checks _site
#   ruby scripts/check_links.rb path/to/site
#
# Exits 1 and lists each problem when anything is missing, so the deploy workflow stops.

require "cgi"
require "set"
require "pathname"

root = Pathname.new(ARGV[0] || "_site").expand_path
abort "No built site at #{root}" unless root.directory?

ATTRS = %w[href src poster data-full data-video data-src data-facade-src].freeze
EXTERNAL = %r{\A(?:[a-z][a-z0-9+.-]*:|//)}i

pages = Dir[root.join("**/*.html")].map { |f| Pathname.new(f) }
ids = Hash.new { |h, page| h[page] = File.read(page).scan(/\sid="([^"]+)"/).flatten.to_set }

def refs(html)
  found = []
  html.scan(/\s(#{ATTRS.join("|")})="([^"]*)"/) { |attr, v| found << [attr, v] }
  html.scan(/\ssrcset="([^"]*)"/) { |(v)| v.split(",").each { |c| found << ["srcset", c.strip.split(/\s+/).first] } }
  html.scan(/url\(\s*['"]?([^'")]+)['"]?\s*\)/) { |(v)| found << ["url()", v] }
  found
end

problems = []
checked = 0
pages.each do |page|
  html = File.read(page)
  # JSON-LD and inline scripts carry URLs that are absolute or built at runtime; only markup is checked
  markup = html.gsub(%r{<script\b.*?</script>}m, "")
  refs(markup).each do |attr, raw|
    value = CGI.unescapeHTML(raw.to_s.strip)
    next if value.empty? || value.match?(EXTERNAL) || value.include?("{{")
    checked += 1
    path, fragment = value.split("#", 2)
    path = path.split("?", 2).first.to_s

    target =
      if path.empty? then page
      elsif path.start_with?("/") then root.join(path.delete_prefix("/"))
      else page.dirname.join(path)
      end
    target = target.join("index.html") if target.directory?
    target = Pathname.new("#{target}.html") if !target.exist? && Pathname.new("#{target}.html").exist?

    unless target.exist?
      problems << "#{page.relative_path_from(root)}: #{attr} → #{value} (file not found)"
      next
    end
    next if fragment.nil? || fragment.empty? || target.extname != ".html"
    next if ids[target].include?(CGI.unescape(fragment))
    problems << "#{page.relative_path_from(root)}: #{attr} → #{value} (no element with id=\"#{fragment}\")"
  end
end

if problems.empty?
  puts "Checked #{checked} internal references across #{pages.size} pages; all of them resolve."
else
  puts "#{problems.size} broken internal reference#{"s" unless problems.size == 1}:"
  problems.uniq.sort.each { |p| puts "  #{p}" }
  exit 1
end
