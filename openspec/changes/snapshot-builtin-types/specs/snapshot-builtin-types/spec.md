# 快照 VM 内置类型

## Purpose

为快照 VM 的基础语义提供统一的内置类型表示，使类型注解、别名和普通函数签名可共享这些类型，并为后续收窄保留其值域区别。

## ADDED Requirements

### Requirement: 内置类型保留各自的值域

快照 VM 的共享类型解析 SHALL 识别 `any`、`unknown`、`truly`、`falsy` 和 `never`。`any` 表示任意值类型，`unknown` 排除 `nil`，`truly` 排除 `nil` 和 `false`；这三者 SHALL 保持独立的开放类型，不展开成具体类型列表。`falsy` SHALL 表示 `false | nil`；`never` SHALL 表示空类型，而非 `nil` 或未完成。

#### Scenario: 从类型注解与别名识别预设
- **WHEN** 单局部的 `---@type` 直接使用预设名称或通过普通别名引用该名称
- **THEN** 查询 SHALL 完成并给出相应预设；`falsy` 包含字面量 `false` 和 `nil`，不把 `false` 扩大成 `boolean`

#### Scenario: 空类型、nil 和未完成各不相同
- **WHEN** 分别查询标注为 `never`、`nil` 和尚未声明类型名的局部绑定
- **THEN** 查询 SHALL 分别得到已完成的空类型、已完成的 `nil` 和未完成

#### Scenario: 普通函数签名复用预设语义
- **WHEN** 普通函数的固定形参和返回项使用内置预设，并在返回列表中包含 `falsy`、显式 `nil` 和 `never`
- **THEN** 签名和调用 SHALL 保留这些类型的表示及其返回位置，不读取函数体
