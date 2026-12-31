---
"@spree/dashboard-core": patch
---

Added `TimeSeriesChart`, `MetricTile`, `GrowthBadge`, `ReportSkeleton` and `OperationsCard`, moved from the dashboard so every panel can show them, with the reporting helpers `formatMetric`, `formatBucket`, `entityDimension`, `rawDimension`, `metaString` and `metricNumberForChart`, and the date helpers `presetDateRange` and `calendarDay`.
