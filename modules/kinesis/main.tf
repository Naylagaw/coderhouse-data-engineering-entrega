data "aws_caller_identity" "current" {}

locals {
  # 1 MB/s de entrada por shard. Nunca menos de 2, como pide la consigna.
  shard_count = max(2, ceil(var.ingest_mb_per_second / 1))

  stream_name   = "${var.name_prefix}-eventos"
  firehose_name = "${var.name_prefix}-eventos-a-bronze"
}

# ---------- Stream ----------
resource "aws_kinesis_stream" "eventos" {
  name             = local.stream_name
  shard_count      = local.shard_count
  retention_period = 24

  stream_mode_details {
    stream_mode = "PROVISIONED"
  }

  encryption_type = "KMS"
  kms_key_id      = "alias/aws/kinesis" # clave administrada por AWS

  tags = merge(var.tags, { Name = local.stream_name })
}

# ---------- Logs de Firehose ----------
resource "aws_cloudwatch_log_group" "firehose" {
  name              = "/aws/kinesisfirehose/${local.firehose_name}"
  retention_in_days = 7
  tags              = var.tags
}

resource "aws_cloudwatch_log_stream" "firehose" {
  name           = "S3Delivery"
  log_group_name = aws_cloudwatch_log_group.firehose.name
}

# ---------- Rol IAM de Firehose ----------
data "aws_iam_policy_document" "firehose_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["firehose.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "firehose" {
  name               = "${var.name_prefix}-rol-firehose"
  assume_role_policy = data.aws_iam_policy_document.firehose_trust.json
  tags               = var.tags
}

data "aws_iam_policy_document" "firehose" {
  statement {
    sid = "LeerStream"
    actions = [
      "kinesis:DescribeStream",
      "kinesis:GetShardIterator",
      "kinesis:GetRecords",
      "kinesis:ListShards",
    ]
    resources = [aws_kinesis_stream.eventos.arn]
  }

  # El stream está cifrado: sin Decrypt, Firehose no puede leerlo.
  statement {
    sid       = "DescifrarStream"
    actions   = ["kms:Decrypt"]
    resources = ["arn:aws:kms:${var.region}:${data.aws_caller_identity.current.account_id}:key/*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["kinesis.${var.region}.amazonaws.com"]
    }
  }

  statement {
    sid = "UsarBucket"
    actions = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
      "s3:ListBucketMultipartUploads",
    ]
    resources = [var.bucket_arn]
  }

  statement {
    sid = "EscribirObjetos"
    actions = [
      "s3:PutObject",
      "s3:GetObject",
      "s3:AbortMultipartUpload",
    ]
    resources = [
      "${var.bucket_arn}/ingesta/*",
      "${var.bucket_arn}/ingesta-errores/*",
    ]
  }

  statement {
    sid       = "EscribirLogs"
    actions   = ["logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.firehose.arn}:log-stream:*"]
  }
}

resource "aws_iam_role_policy" "firehose" {
  name   = "${var.name_prefix}-firehose"
  role   = aws_iam_role.firehose.id
  policy = data.aws_iam_policy_document.firehose.json
}

# ---------- Firehose: stream -> S3 (bronze) ----------
resource "aws_kinesis_firehose_delivery_stream" "bronze" {
  name        = local.firehose_name
  destination = "extended_s3" # el provider v5+ ya no acepta "s3"

  kinesis_source_configuration {
    kinesis_stream_arn = aws_kinesis_stream.eventos.arn
    role_arn           = aws_iam_role.firehose.arn
  }

  extended_s3_configuration {
    role_arn   = aws_iam_role.firehose.arn
    bucket_arn = var.bucket_arn

    prefix = "ingesta/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/"
    # Obligatorio cuando prefix tiene expresiones.
    error_output_prefix = "ingesta-errores/!{firehose:error-output-type}/year=!{timestamp:yyyy}/"

    # Buffer agresivo: entrega al llegar a 5 MB o a los 60 s, lo que ocurra primero.
    buffering_size     = 5
    buffering_interval = 60

    cloudwatch_logging_options {
      enabled         = true
      log_group_name  = aws_cloudwatch_log_group.firehose.name
      log_stream_name = aws_cloudwatch_log_stream.firehose.name
    }
  }

  tags = var.tags

  # Firehose valida los permisos al crearse: la política tiene que existir antes.
  depends_on = [aws_iam_role_policy.firehose]
}

# ---------- Alarmas de throttling ----------
resource "aws_cloudwatch_metric_alarm" "throttling" {
  for_each = {
    lectura   = "ReadProvisionedThroughputExceeded"
    escritura = "WriteProvisionedThroughputExceeded"
  }

  alarm_name          = "${local.stream_name}-throttling-${each.key}"
  alarm_description   = "Kinesis rechazó operaciones de ${each.key} por superar la capacidad de los shards"
  namespace           = "AWS/Kinesis"
  metric_name         = each.value
  dimensions          = { StreamName = aws_kinesis_stream.eventos.name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  tags                = var.tags
}
