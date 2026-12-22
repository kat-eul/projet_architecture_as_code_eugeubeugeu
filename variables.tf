variable "region" {
  type    = string
  default = "us-east-1"
}

variable "ami_id" {
  type    = string
  default = "ami-0f8a61b66d1accaee"
}

variable "key_name" {
  type    = string
  default = "vockey"
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "asg_min_size" {
  type    = number
  default = 2
}

variable "asg_desired_capacity" {
  type    = number
  default = 2
}

variable "asg_max_size" {
  type    = number
  default = 6
}