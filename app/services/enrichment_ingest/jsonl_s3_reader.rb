# frozen_string_literal: true

require "zlib"

module EnrichmentIngest
  # Lists and streams gzipped JSONL objects from an S3 prefix, yielding
  # batches sized to stay under SQS message limits when enqueued.
  class JsonlS3Reader
    # SQS limit is 256KB; stay conservative for encoding overhead.
    DEFAULT_MAX_BATCH_BYTES = 150_000

    def initialize(bucket:, prefix:, max_batch_bytes: DEFAULT_MAX_BATCH_BYTES, s3_client: nil)
      raise ArgumentError, "bucket is required" if bucket.blank?
      raise ArgumentError, "prefix is required" if prefix.blank?

      @bucket = bucket
      @prefix = prefix.end_with?("/") ? prefix : "#{prefix}/"
      @max_batch_bytes = max_batch_bytes
      @s3 = s3_client || Aws::S3::Client.new
    end

    def object_keys
      keys = []
      token = nil

      loop do
        response = @s3.list_objects_v2(
          bucket: @bucket,
          prefix: @prefix,
          continuation_token: token,
        )

        Array(response.contents).each do |object|
          next unless object.key.end_with?(".jsonl.gz")

          keys << object.key
        end

        break unless response.is_truncated

        token = response.next_continuation_token
      end

      keys.sort!
    end

    # Yields [lines, object_key] for each batch under the prefix.
    def each_batch
      keys = object_keys
      raise ArgumentError, "No .jsonl.gz objects found at s3://#{@bucket}/#{@prefix}" if keys.empty?

      Rails.logger.info("EnrichmentIngest::JsonlS3Reader: found #{keys.size} object(s) at s3://#{@bucket}/#{@prefix}")

      keys.each do |object_key|
        each_batch_for_object(object_key) { |lines| yield lines, object_key }
      end
    end

    private
      def each_batch_for_object(object_key)
        Rails.logger.info("EnrichmentIngest::JsonlS3Reader: begin s3://#{@bucket}/#{object_key}")

        buffer = +""
        line_no = 0
        batch_lines = []
        batch_bytes = 0
        inflater = Zlib::Inflate.new(Zlib::MAX_WBITS + 16)

        flush = lambda do
          return if batch_lines.empty?

          yield batch_lines.dup
          batch_lines.clear
          batch_bytes = 0
        end

        enqueue_line = lambda do |raw|
          line = raw.strip
          return if line.empty?

          line_no += 1
          line_bytes = line.bytesize + 1

          if line_bytes > @max_batch_bytes
            raise "Single JSONL line at #{object_key}:#{line_no} is #{line_bytes} bytes, exceeds max_batch_bytes=#{@max_batch_bytes}."
          end

          flush.call if (batch_bytes + line_bytes) > @max_batch_bytes

          batch_lines << line
          batch_bytes += line_bytes
        end

        consume_chunk = lambda do |chunk|
          next if chunk.empty?

          buffer << chunk

          while (idx = buffer.index("\n"))
            enqueue_line.call(buffer.slice!(0..idx).delete_suffix("\n"))
          end
        end

        begin
          @s3.get_object(bucket: @bucket, key: object_key) do |chunk|
            consume_chunk.call(inflater.inflate(chunk))
          end
          consume_chunk.call(inflater.finish)
        ensure
          inflater.close
        end

        enqueue_line.call(buffer) unless buffer.strip.empty?
        flush.call

        Rails.logger.info("EnrichmentIngest::JsonlS3Reader: finished s3://#{@bucket}/#{object_key} (lines_seen=#{line_no})")
      end
  end
end
