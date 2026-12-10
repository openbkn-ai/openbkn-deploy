# Vega 索引模板

内置 OpenSearch 升级到 3.10.1 并就绪后，安装器初始化 `openbkn-vega` 索引模板。全新安装 3.10.1、重复安装检查时同样执行。旧版 2.19 不执行此初始化；外部集群和自定义镜像由管理员管理。

模板仅匹配 `vega-dataset-*` 和 `vega-build-*`，设置如下：

- `number_of_shards: 1`。
- `number_of_replicas: 0`，为创建时的副本基数。
- `auto_expand_replicas: "0-1"`，单个数据节点时 0 副本，两个及以上数据节点时最多 1 个副本。

部署配置通过环境变量覆盖：

| 变量 | 默认值 | 用途 |
|---|---|---|
| `OPENSEARCH_VEGA_TEMPLATE_ENABLED` | `true` | 设置 `false`，交由管理员维护 |
| `OPENSEARCH_VEGA_TEMPLATE_SHARDS` | `1` | 正整数，主分片数 |
| `OPENSEARCH_VEGA_TEMPLATE_PRIORITY` | `100` | 非负整数，模板优先级 |

脚本在内置 OpenSearch 容器内调用本机 API，复用容器已有凭据；使用 Shell 和 Helm 处理模板，不新增 Python、PyYAML 或 jq 依赖。

配置一致时跳过更新。同名模板没有 `managed_by: openbkn-deploy` 标记时拒绝覆盖；发现优先级不低于本模板、匹配范围可能重叠的其他模板时停止并报告名称。重叠检查按通配符前缀保守判断，需要管理员确认冲突或配置优先级，不自动删除其他模板。

模板只作用于新索引。Vega 创建索引时显式指定的设置优先于模板。扩容后已有索引是否自动增加副本，取决于这些索引自身是否已启用自动副本，并不由后续模板更新决定。

已有索引如需调整，先确认当前节点、磁盘和分片容量，再由管理员通过 OpenSearch API 单独修改，例如：

```http
PUT /vega-dataset-*,vega-build-*/_settings
{
  "index": {
    "number_of_replicas": 0,
    "auto_expand_replicas": "0-1"
  }
}
```

以上操作不会由安装器自动执行。自动副本方案在分片额度临界位置的创建行为仍需单独验收；仅配置模板不代表 #116 的全部验收项已经完成。
