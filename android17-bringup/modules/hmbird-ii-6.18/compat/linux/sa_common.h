/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _OPLUS_SA_COMMON_COMPAT_H_
#define _OPLUS_SA_COMMON_COMPAT_H_

#include <linux/sched.h>
#include <linux/kthread.h>

#define SA_TYPE_LIGHT			(1 << 0)
#define SA_TYPE_HEAVY			(1 << 1)
#define SA_TYPE_ANIMATOR		(1 << 2)
#define SA_TYPE_LISTPICK		(1 << 3)
#define SA_TYPE_MQ_VIP			(1 << 4)
#define SA_TYPE_SWIFT			(1 << 14)
#define SA_TYPE_ONCE			(1 << 15)
#define SA_TYPE_INHERIT			(1 << 16)
#define SA_TYPE_COMBINED		(1 << 17)
#define SA_TYPE_URGENT_MASK		(SA_TYPE_LIGHT | SA_TYPE_ANIMATOR | SA_TYPE_SWIFT)
#define SCHED_ASSIST_UX_MASK		(SA_TYPE_LIGHT | SA_TYPE_HEAVY | SA_TYPE_ANIMATOR | SA_TYPE_LISTPICK | SA_TYPE_SWIFT)
#define SCHED_ASSIST_UX_PRIORITY_MASK	(0xFF000000)
#define SCHED_ASSIST_UX_PRIORITY_SHIFT	24

struct oplus_task_struct {
	u64 locking_start_time;
	int ux_state;
};

#if IS_ENABLED(CONFIG_OPLUS_FEATURE_SCHED_ASSIST)
extern int global_sched_assist_enabled;
extern int oplus_get_ux_state(struct task_struct *task);
extern bool test_task_ux(struct task_struct *task);
extern struct oplus_task_struct *get_oplus_task_struct(struct task_struct *t);
#else
extern bool test_task_ux(struct task_struct *task);
static const int global_sched_assist_enabled = 0;
static inline int oplus_get_ux_state(struct task_struct *task)
{
	return 0;
}
static inline struct oplus_task_struct *get_oplus_task_struct(struct task_struct *t)
{
	return NULL;
}
#endif


static inline bool test_task_is_fair(struct task_struct *task)
{
	if (!task)
		return false;
	return (task->policy == SCHED_NORMAL || task->policy == SCHED_BATCH);
}

#endif /* _OPLUS_SA_COMMON_COMPAT_H_ */
