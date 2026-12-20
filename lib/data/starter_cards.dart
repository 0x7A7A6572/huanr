import '../domain/models.dart';

class StarterCards {
  List<StudyCard> initial() {
    int nextId = 1;
    StudyCard vocabulary(String content, String answer) => StudyCard(
          id: nextId++,
          content: composeAnswerContent(content, answer: answer),
          tag: '英语词汇',
        );
    StudyCard knowledge(String content, String tag) => StudyCard(
          id: nextId++,
          content: content,
          tag: tag,
        );
    return <StudyCard>[
      vocabulary('abandon', 'v. 放弃；抛弃'),
      vocabulary('curious', 'adj. 好奇的；求知欲强的'),
      vocabulary('maintain', 'v. 维持；保养；坚持'),
      vocabulary('efficient', 'adj. 有效率的；高效的'),
      vocabulary('consequence', 'n. 结果；后果'),
      vocabulary('opportunity', 'n. 机会；时机'),
      vocabulary('accurate', 'adj. 准确的；精确的'),
      vocabulary('benefit', 'n. 益处；v. 使受益'),
      vocabulary('如何记忆 “available”？', 'adj. 可获得的；有空的'),
      vocabulary('reduce', 'v. 减少；降低'),
      vocabulary('require', 'v. 需要；要求'),
      vocabulary('confident', 'adj. 自信的；确信的'),
      vocabulary('environment', 'n. 环境；周围状况'),
      vocabulary('improve', 'v. 改进；改善'),
      vocabulary('选择 “important” 的近义词', 'significant / essential'),
      vocabulary('反义词：temporary', 'permanent（永久的）'),
      vocabulary('decision', 'n. 决定；抉择'),
      vocabulary('表达“取决于”', 'depend on'),
      knowledge('牛顿第二定律：物体的加速度与所受合外力成正比，与质量成反比。公式：F = ma。', '物理'),
      knowledge(
          '二次方程 ax² + bx + c = 0 的判别式：Δ = b² − 4ac。Δ > 0 有两个实根，Δ = 0 有一个重根，Δ < 0 无实根。',
          '数学'),
      knowledge('光合作用：植物利用光能，将二氧化碳和水转化为有机物并释放氧气。', '生物'),
      knowledge('《中华人民共和国民法典》：民事主体的人身权利、财产权利以及其他合法权益受法律保护。', '法律'),
      knowledge('沉没成本是已经发生且无法收回的成本。做决策时应关注未来的增量收益和成本。', '经济学'),
      knowledge('费曼学习法：尝试用简单语言讲清一个概念，发现讲不清的地方，再回去补足理解。', '学习方法'),
    ];
  }

  List<StudyCard> additional(int firstId) {
    int nextId = firstId;
    StudyCard vocabulary(String content, String answer) => StudyCard(
          id: nextId++,
          content: composeAnswerContent(content, answer: answer),
          tag: '英语词汇',
        );
    StudyCard knowledge(String content, String tag) => StudyCard(
          id: nextId++,
          content: content,
          tag: tag,
        );

    return <StudyCard>[
      vocabulary('adapt', 'v. 适应；改编'),
      vocabulary('approach', 'n. 方法；v. 接近'),
      vocabulary('assume', 'v. 假设；承担'),
      vocabulary('available', 'adj. 可获得的；有空的'),
      vocabulary('challenge', 'n. 挑战；v. 向……挑战'),
      vocabulary('communicate', 'v. 沟通；交流'),
      vocabulary('concentrate', 'v. 集中注意力'),
      vocabulary('consider', 'v. 考虑；认为'),
      vocabulary('contribute', 'v. 贡献；促成'),
      vocabulary('describe', 'v. 描述；形容'),
      vocabulary('evidence', 'n. 证据；迹象'),
      vocabulary('feature', 'n. 特征；v. 以……为特色'),
      vocabulary('independent', 'adj. 独立的；自主的'),
      vocabulary('occur', 'v. 发生；出现'),
      vocabulary('participate', 'v. 参加；参与'),
      vocabulary('similar', 'adj. 相似的；类似的'),
      vocabulary('specific', 'adj. 明确的；具体的'),
      vocabulary('suggest', 'v. 建议；表明'),
      vocabulary('various', 'adj. 各种各样的'),
      vocabulary('表达“另一方面”', 'on the other hand'),
      vocabulary('表达“因此”', 'therefore / as a result'),
      vocabulary('表达“例如”', 'for example / for instance'),
      knowledge('勾股定理：直角三角形两条直角边长的平方和，等于斜边长的平方。', '数学'),
      knowledge('圆的面积公式：S = πr²；周长公式：C = 2πr。', '数学'),
      knowledge('三角形内角和为 180°；三角形任意两边之和大于第三边。', '数学'),
      knowledge('一次函数 y = kx + b 的图像是一条直线；k 表示斜率，b 表示纵截距。', '数学'),
      knowledge('概率的基本范围是 0 到 1。必然事件概率为 1，不可能事件概率为 0。', '数学'),
      knowledge('平均数是总和除以数量；中位数是排序后位于中间的数，对极端值较不敏感。', '数学'),
      knowledge('牛顿第一定律：物体在不受外力或所受合外力为零时，保持静止或匀速直线运动。', '物理'),
      knowledge('牛顿第三定律：两个物体间的作用力和反作用力大小相等、方向相反，作用在不同物体上。', '物理'),
      knowledge('密度公式：ρ = m / V，即密度等于质量除以体积。', '物理'),
      knowledge('欧姆定律：在温度等条件不变时，电流 I = U / R。', '物理'),
      knowledge('动能与质量和速度有关：Eₖ = ½mv²。速度增加时，动能按速度平方增加。', '物理'),
      knowledge('声音需要介质传播，真空中不能传播声音。音调与频率有关，响度与振幅有关。', '物理'),
      knowledge('植物光合作用利用光能，将二氧化碳和水转化为有机物，并释放氧气。', '生物'),
      knowledge('细胞是生物体结构和生命活动的基本单位；病毒没有细胞结构。', '生物'),
      knowledge('DNA 携带遗传信息；基因是 DNA 上具有遗传效应的片段。', '生物'),
      knowledge('生态系统由生物群落及其环境组成，包含生产者、消费者和分解者等角色。', '生物'),
      knowledge('人体血液循环分为体循环和肺循环，心脏为血液循环提供动力。', '生物'),
      knowledge('蒸发可以在液体表面发生；沸腾在液体内部和表面同时发生，并达到沸点。', '科学常识'),
      knowledge('地球自转一周约 24 小时，形成昼夜交替；地球公转一周约一年。', '地理'),
      knowledge('纬度表示地点相对赤道的南北位置；经度表示相对本初子午线的东西位置。', '地理'),
      knowledge('水循环包括蒸发、凝结、降水、径流和下渗等过程。', '地理'),
      knowledge('间隔复习是在逐渐拉长的时间间隔中重复回忆，有助于减缓遗忘。', '学习方法'),
      knowledge('主动回忆是先尝试从记忆中提取答案，再核对资料；比反复阅读更能暴露知识空缺。', '学习方法'),
      knowledge('把大任务拆成下一步可执行的小动作，可以减少启动时的犹豫。', '学习方法'),
    ];
  }
}
