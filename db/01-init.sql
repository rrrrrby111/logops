CREATE TABLE IF NOT EXISTS daily_metrics (
    report_date DATE NOT NULL,
    section TEXT NOT NULL,
    metric_key TEXT NOT NULL,
    metric_value BIGINT NOT NULL CHECK (metric_value >= 0),
    PRIMARY KEY (report_date, section, metric_key)
);