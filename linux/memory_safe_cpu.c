// SPDX-License-Identifier: GPL-2.0
#include <linux/bitops.h>
#include <linux/errno.h>
#include <linux/io.h>
#include <linux/ioport.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/sysfs.h>

#define MSC_REG_CONTROL       0x000
#define MSC_REG_STATUS        0x004
#define MSC_REG_PC            0x008
#define MSC_REG_RAX_LOW       0x00c
#define MSC_REG_RAX_HIGH      0x010
#define MSC_REG_RBX_LOW       0x014
#define MSC_REG_RBX_HIGH      0x018
#define MSC_PROGRAM_BASE      0x100
#define MSC_PROGRAM_CAPACITY  256
#define MSC_STATUS_RUNNING    BIT(0)
#define MSC_STATUS_HALTED     BIT(1)
#define MSC_STATUS_FAULT      BIT(2)

struct mscpu {
	struct device *dev;
	void __iomem *base;
	struct mutex lock;
	size_t program_size;
	struct bin_attribute program_attr;
};

static ssize_t program_write(struct file *file, struct kobject *kobj,
			     struct bin_attribute *attr, char *buf,
			     loff_t offset, size_t count)
{
	struct device *dev = kobj_to_dev(kobj);
	struct mscpu *cpu = dev_get_drvdata(dev);
	size_t i;
	u32 status;

	if (offset != 0 || count == 0 || count >= MSC_PROGRAM_CAPACITY)
		return -EINVAL;

	mutex_lock(&cpu->lock);
	status = readl(cpu->base + MSC_REG_STATUS);
	if (status & MSC_STATUS_RUNNING) {
		mutex_unlock(&cpu->lock);
		return -EBUSY;
	}

	for (i = 0; i < count; i++)
		writeb(buf[i], cpu->base + MSC_PROGRAM_BASE + i);
	writeb(0xf4, cpu->base + MSC_PROGRAM_BASE + count);
	cpu->program_size = count;
	mutex_unlock(&cpu->lock);

	return count;
}

static ssize_t run_store(struct device *dev, struct device_attribute *attr,
			 const char *buf, size_t count)
{
	struct mscpu *cpu = dev_get_drvdata(dev);
	bool run;

	if (kstrtobool(buf, &run) || !run)
		return -EINVAL;

	mutex_lock(&cpu->lock);
	if (!cpu->program_size) {
		mutex_unlock(&cpu->lock);
		return -EINVAL;
	}
	if (readl(cpu->base + MSC_REG_STATUS) & MSC_STATUS_RUNNING) {
		mutex_unlock(&cpu->lock);
		return -EBUSY;
	}

	writel(BIT(1), cpu->base + MSC_REG_CONTROL);
	writel(BIT(0), cpu->base + MSC_REG_CONTROL);
	mutex_unlock(&cpu->lock);

	return count;
}
static DEVICE_ATTR_WO(run);

static ssize_t status_show(struct device *dev, struct device_attribute *attr,
			   char *buf)
{
	struct mscpu *cpu = dev_get_drvdata(dev);
	u32 status = readl(cpu->base + MSC_REG_STATUS);
	u64 rax = readl(cpu->base + MSC_REG_RAX_LOW);
	u64 rbx = readl(cpu->base + MSC_REG_RBX_LOW);

	rax |= (u64)readl(cpu->base + MSC_REG_RAX_HIGH) << 32;
	rbx |= (u64)readl(cpu->base + MSC_REG_RBX_HIGH) << 32;

	return sysfs_emit(buf,
			  "state=%s pc=0x%08x rax=0x%016llx rbx=0x%016llx\n",
			  status & MSC_STATUS_FAULT ? "fault" :
			  status & MSC_STATUS_HALTED ? "halted" :
			  status & MSC_STATUS_RUNNING ? "running" : "idle",
			  readl(cpu->base + MSC_REG_PC),
			  (unsigned long long)rax,
			  (unsigned long long)rbx);
}
static DEVICE_ATTR_RO(status);

static struct attribute *mscpu_attrs[] = {
	&dev_attr_run.attr,
	&dev_attr_status.attr,
	NULL,
};

static const struct attribute_group mscpu_attr_group = {
	.attrs = mscpu_attrs,
};

static void mscpu_remove_program_file(void *data)
{
	struct mscpu *cpu = data;

	sysfs_remove_bin_file(&cpu->dev->kobj, &cpu->program_attr);
}

static void mscpu_reset(void *data)
{
	struct mscpu *cpu = data;

	writel(BIT(1), cpu->base + MSC_REG_CONTROL);
}

static int mscpu_probe(struct platform_device *pdev)
{
	struct mscpu *cpu;
	struct resource *res;
	int ret;

	cpu = devm_kzalloc(&pdev->dev, sizeof(*cpu), GFP_KERNEL);
	if (!cpu)
		return -ENOMEM;

	cpu->dev = &pdev->dev;
	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!res || resource_size(res) < MSC_PROGRAM_BASE + MSC_PROGRAM_CAPACITY)
		return dev_err_probe(&pdev->dev, -EINVAL, "MMIO resource is too small\n");

	cpu->base = devm_ioremap_resource(&pdev->dev, res);
	if (IS_ERR(cpu->base))
		return dev_err_probe(&pdev->dev, PTR_ERR(cpu->base),
				     "failed to map MMIO resource\n");

	mutex_init(&cpu->lock);
	platform_set_drvdata(pdev, cpu);
	mscpu_reset(cpu);
	ret = devm_add_action_or_reset(&pdev->dev, mscpu_reset, cpu);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "failed to register reset action\n");

	ret = devm_device_add_group(&pdev->dev, &mscpu_attr_group);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "failed to create sysfs group\n");

	cpu->program_attr.attr.name = "program";
	cpu->program_attr.attr.mode = 0200;
	cpu->program_attr.size = MSC_PROGRAM_CAPACITY - 1;
	cpu->program_attr.write = program_write;
	ret = sysfs_create_bin_file(&pdev->dev.kobj, &cpu->program_attr);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "failed to create program file\n");

	ret = devm_add_action_or_reset(&pdev->dev, mscpu_remove_program_file, cpu);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "failed to register cleanup action\n");

	dev_info(&pdev->dev, "memory-safe CPU AXI-Lite driver initialized\n");
	return 0;
}

static const struct of_device_id mscpu_of_match[] = {
	{ .compatible = "0200134,memory-safe-cpu-1.0" },
	{}
};
MODULE_DEVICE_TABLE(of, mscpu_of_match);

static struct platform_driver mscpu_driver = {
	.probe = mscpu_probe,
	.driver = {
		.name = "memory-safe-cpu",
		.of_match_table = mscpu_of_match,
	},
};
module_platform_driver(mscpu_driver);

MODULE_DESCRIPTION("Linux platform driver for the memory-safe CPU AXI-Lite core");
MODULE_AUTHOR("0200134");
MODULE_LICENSE("GPL");
