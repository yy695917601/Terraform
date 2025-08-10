import sys
from pyspark.context import SparkContext
from pyspark.sql.functions import window, avg, col, hour, minute, dayofweek

# AWS Glue boilerplate
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions

args = getResolvedOptions(sys.argv, ['JOB_NAME'])
sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session
job = Job(glueContext)
job.init(args['JOB_NAME'], args)

# Read cleaned Parquet data from S3
df = spark.read.parquet("s3://temperature-file-bucket-2025/cleaned/")

# Cast timestamp to actual timestamp type
df = df.withColumn("timestamp", col("timestamp").cast("timestamp"))

# Aggregate using 5-minute window
agg = df.groupBy(window("timestamp", "5 minutes")).agg(
    avg("temperature").alias("avg_temperature"),
    avg("humidity").alias("avg_humidity")
)

# Add derived time-based features
result = agg.withColumn("window_start", col("window.start")) \
            .withColumn("hour", hour("window.start")) \
            .withColumn("minute", minute("window.start")) \
            .withColumn("dayofweek", dayofweek("window.start")) \
            .select(
                col("avg_temperature").alias("label"),  # Target variable
                col("avg_humidity").alias("feature_1"),
                col("hour").alias("feature_2")
            )

# Write to S3 as CSV with no header (SageMaker requirement)
result.write.mode("overwrite") \
      .option("header", "false") \
      .format("csv") \
      .save("s3://temperature-file-bucket-2025/processed/")

job.commit()