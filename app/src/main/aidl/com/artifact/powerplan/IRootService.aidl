package com.artifact.powerplan;

interface IRootService {
    void destroy() = 16777114; // reserved by Shizuku
    int uid() = 1;
    String run(String script) = 2;
}
