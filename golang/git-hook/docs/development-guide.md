# 构建说明

pushguard使用go开发，通过静态编译的形式引入libgit2

通过--tags标识，支持两种编译模式`生产`和`debug`。`debug`模式会将大量debug信息输出到客户端，除此之外没有其他差别

# 基础依赖
|序号|名称|版本|
|:-:|:-|:-|
|1|go|1.18及以上|
|2|gcc|9及以上|
|3|make|~|
|4|cmake|~|
|5|pkg-config|~|

# 编译（生产模式）
```shell
# clone
git clone <REPO_URL>

# 切换目录
cd git-hook

# 编译
make
```
# 编译（debug模式）
```shell
# clone
git clone <REPO_URL>

# 切换目录
cd git-hook

# 编译
make debug
```

# 启用钩子
将~/.gitconfig中的`core.hooksPath`配置到项目目录下的bin即可
```shell
git config --global core.hookspath #{PATH_TO_GIT_HOOK}/bin

cat ~/.gitconfig
> [core]
> 	hooksPath = #{PATH_TO_GIT_HOOK}/bin
```
