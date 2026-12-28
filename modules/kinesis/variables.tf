variable "name_prefix" {
  description = "Prefijo de nombres (entorno), p. ej. pulso-dev"
  type        = string
}

variable "region" {
  description = "Región AWS"
  type        = string
}

variable "bucket_arn" {
  description = "ARN del bucket bronze donde entrega Firehose"
  type        = string
}

variable "ingest_mb_per_second" {
  description = "Throughput de entrada esperado, en MB/s. Define la cantidad de shards."
  type        = number
  default     = 2
  validation {
    condition     = var.ingest_mb_per_second > 0
    error_message = "ingest_mb_per_second debe ser mayor que 0."
  }
}

variable "tags" {
  description = "Tags comunes"
  type        = map(string)
  default     = {}
}
