output "stream_name" {
  value = aws_kinesis_stream.eventos.name
}

output "shard_count" {
  value = aws_kinesis_stream.eventos.shard_count
}

output "firehose_name" {
  value = aws_kinesis_firehose_delivery_stream.bronze.name
}
