cmake_minimum_required(VERSION 3.22.1)
project(floors C)

add_library(floors SHARED ../../../../native/floors.c)
target_compile_options(floors PRIVATE -O2 -std=c11)
